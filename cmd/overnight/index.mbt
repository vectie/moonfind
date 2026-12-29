///|
/// All source clocks are Beijing local time. Always compare equal-width
/// timestamps. The core String ordering considers length before contents.
fn clock(raw : String) -> String raise {
  guard raw.length() >= 19 && raw[10] == ' ' && raw[13] == ':' && raw[16] == ':' else {
    fail("No release clock")
  }
  let s = raw[:19].to_owned()
  ignore(date(s[:10].to_owned()))
  for start in [11, 14, 17] {
    let part = s[start:start + 2]
    guard part.iter().all(c => c is ('0'..<='9')) &&
      @string.parse_int(part.to_owned()) < (if start == 11 { 24 } else { 60 }) else {
      fail("Invalid time")
    }
  }
  s
}

///|
#derive(ToJson, FromJson)
priv struct Event {
  id : String
  source : String
  title : String
  published : String
  available : String
  codes : Array[String]
  link : String
}

///|
fn filing(item : Json) -> Event? raise {
  guard item
    is {
      "title": String(title),
      "display_time": String(show),
      "eiTime": String(ingest),
      "codes": Array(stocks),
      "art_code": String(key),
      ..
    } else {
    return None
  }
  let codes : Array[String] = []
  for row in stocks {
    if row is { "stock_code": String(code), "market_code": String(m), .. } &&
      code.length() == 6 {
      if m == "0" && code.has_prefix("00") {
        codes.push(code + ".SZ")
      }
      if m == "1" && code.has_prefix("60") {
        codes.push(code + ".SH")
      }
    }
  }
  guard !codes.is_empty() else { return None }
  let published = clock(show)
  let delivered = clock(ingest)
  let ticker = codes[0][:6].to_owned()
  Some({
    id: key,
    source: "filing",
    title,
    published,
    available: if published > delivered {
      published
    } else {
      delivered
    },
    codes,
    link: "https://data.eastmoney.com/notices/detail/" +
    ticker +
    "/" +
    key +
    ".html",
  })
}

///|
fn release(item : Json, channel : String) -> Event? raise {
  guard item
    is {
      "id": Number(key, ..),
      "create_time": String(issued),
      "update_time": String(edit),
      "rich_text": String(title),
      "is_delete": 0,
      "ext": String(more),
      ..
    } else {
    return None
  }
  let published = clock(issued)
  let updated = clock(edit)
  let ext = @json.parse(more) catch { _ => Json::null() }
  let link = if ext is { "docurl": String(link), .. } &&
    link.has_prefix("https://finance.sina.com.cn/") {
    link
  } else {
    "https://finance.sina.com.cn/7x24/?id=" + key.to_int64().to_string()
  }
  Some({
    id: "sina-" + key.to_int64().to_string(),
    source: channel,
    title,
    published,
    available: if updated > published {
      updated
    } else {
      published
    },
    codes: [],
    link,
  })
}

///|
async fn catalog(
  root : String,
  first : String,
  last : String,
  output : String,
) -> Unit {
  let ids = Set([])
  let events : Array[Event] = []
  let receipts : Array[Json] = []
  let mut bad = 0
  async fn load(url : String, channel : String) -> (Int32, String) {
    let raw = @fs.read_file(root + "/" + digest(url) + ".json").text()
    let page = @json.parse(raw)
    let rows = entries(page)
    receipts.push({ "url": url, "sha": digest(raw), "rows": rows.length() })
    for item in rows {
      let parsed = try {
        if channel == "filing" {
          filing(item)
        } else {
          release(item, channel)
        }
      } catch {
        _ => {
          bad += 1
          continue
        }
      }
      if parsed is Some(e) &&
        e.published[:10].to_owned() >= first &&
        e.available[:10].to_owned() <= last &&
        !ids.contains(channel + e.id) {
        ids.insert(channel + e.id)
        events.push(e)
      }
    }
    let total = if page is { "data": { "total_hits": Number(n, ..), .. }, .. } {
      n.to_int()
    } else {
      0
    }
    let until = if rows.last() is Some({ "create_time": String(t), .. }) {
      clock(t)[:10].to_owned()
    } else {
      ""
    }
    (total, until)
  }
  let mut d = date(first)
  while true {
    let day = d.to_string()[:10].to_owned()
    if day > last {
      break
    }
    let (n, _) = load(notice_url(day, 1), "filing")
    let more = (n + 99) / 100
    for i in 2..<(more + 1) {
      ignore(load(notice_url(day, i), "filing"))
    }
    d = d.add_days(1L)
  }
  for topic in ["1", "2", "7"] {
    for i in 1..<=100 {
      let (_, day) = load(
        wire_url(topic, i),
        if topic == "2" {
          "industry"
        } else {
          "policy"
        },
      )
      guard day != "" else { fail("No release clock") }
      if day < first {
        break
      }
      guard i < 100 else { fail("Wire history truncated") }
    }
  }
  let summary : Json = {
    "first": first,
    "last": last,
    "sources": receipts.length(),
    "clock_errors": bad,
    "documents": events.length(),
  }
  let data : Json = { "summary": summary, "pages": receipts, "events": events }
  save(output, data.stringify())
  println(summary.stringify())
}

///|
fn words(row : Json, key : String) -> Array[String] raise {
  guard row is Object(obj) && obj.get(key) is Some(data) else {
    fail("Missing search group " + key)
  }
  @json.from_json(data)
}

///|
/// Give authors evidence from the development window only. Counts, examples
/// and negative matches all share that boundary, even for edited stories.
fn search(
  events : Array[Event],
  request : Json,
  through : String,
) -> Json raise {
  let result = Map([])
  let avoid = words(request, "avoid")
  for source in ["filing", "policy", "industry"] {
    let out : Array[Json] = []
    for term in words(request, source) {
      let mut count = 0
      let mut example : Json = Json::null()
      for e in events {
        if e.source != source ||
          e.available[:10].to_owned() > through ||
          !e.title.contains(term) ||
          avoid.any(t => e.title.contains(t)) {
          continue
        }
        count += 1
        if example is Null {
          example = {
            "id": e.id,
            "at": e.available,
            "title": e.title[:e.title.length().min(85)].to_owned(),
          }
        }
      }
      out.push({ "term": term, "matches": count, "example": example })
    }
    result[source] = Json::array(out)
  }
  Json::object(result)
}

///|
async fn lookup(index : String, requests : String, through : String) -> Json {
  ignore(date(through))
  let book = @json.parse(@fs.read_file(index).text())
  guard book is { "events": docs, "summary": { "last": String(last), .. }, .. } &&
    last <= through &&
    @json.parse(@fs.read_file(requests).text()) is Array(rows) else {
    fail("Supply only the development index")
  }
  let events : Array[Event] = @json.from_json(docs)
  let results : Array[Json] = []
  for row in rows {
    guard row is { "by": by, "request": query, .. } else {
      fail("Missing query")
    }
    results.push({
      "by": by,
      "evidence": search(events, query, through),
      "request": query,
    })
  }
  { "through": through, "results": results }
}
