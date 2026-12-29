///|
/// Keep the original two-channel index intact. Supplement it with deduplicated
/// wire items and same-ID PDFs, inheriting the conservative notice clock.
async fn impact_index(
  root : String,
  base : String,
  articles : String,
  output : String,
) -> Unit {
  guard @json.parse(@fs.read_file(base).text())
    is {
      "summary": { "first": String(first), "last": String(last), .. },
      "events": items,
      ..
    } &&
    @json.parse(@fs.read_file(articles).text()) is { "events": pages, .. } else {
    fail("Missing event inputs")
  }
  let events : Array[Event] = @json.from_json(items)
  let bodies : Array[Event] = @json.from_json(pages)
  let indexed : Map[String, Event] = Map([])
  let used = Set([])
  for e in events {
    if e.source == "filing" {
      indexed[e.id] = e
    } else {
      used.insert(e.id)
    }
  }
  let mut n = 0
  for b in bodies {
    if b.available[:10].to_owned() > last {
      continue
    }
    guard indexed.get(b.id) is Some(e) &&
      e.published == b.published &&
      e.available == b.available &&
      e.codes == b.codes &&
      b.source == "body" &&
      b.link == article_url(e.id) else {
      fail("Unmatched filing " + b.id)
    }
    events.push(b)
    n += 1
  }
  let mut extra = 0
  for topic in ["4", "9"] {
    for i in 1..<=100 {
      let data = entries(
        @json.parse(
          @fs.read_file(root + "/" + digest(wire_url(topic, i)) + ".json").text(),
        ),
      )
      for item in data {
        if release(item, "external") is Some(e) &&
          e.published[:10].to_owned() >= first &&
          e.available[:10].to_owned() <= last &&
          !used.contains(e.id) {
          used.insert(e.id)
          events.push(e)
          extra += 1
        }
      }
      guard data.last() is Some({ "create_time": String(t), .. }) else {
        fail("No news clock")
      }
      if clock(t)[:10].to_owned() < first {
        break
      }
      guard i < 100 else { fail("Truncated wire") }
    }
  }
  let report : Json = {
    "summary": {
      "first": first,
      "last": last,
      "bodies": n,
      "extra": extra,
      "documents": events.length(),
    },
    "events": events,
  }
  save(output, report.stringify())
}

///|
fn impact_lookup(
  events : Array[Event],
  q : Json,
  audit~ : Bool = false,
) -> Json raise {
  let result = Map([])
  let avoid = words(q, "avoid")
  for key in ["filing", "body", "wire", "product"] {
    let rows : Array[Json] = []
    for word in words(q, key) {
      let mut count = 0
      let mut raw = 0
      let mut example = Json::null()
      for e in events {
        if key == "wire" && e.source is ("body" | "filing") {
          continue
        }
        if key != "wire" && key != "product" && key != e.source {
          continue
        }
        guard e.title.find(word) is Some(i) else { continue }
        raw += 1
        if audit {
          let mut allowed = false
          for part in e.title.split("。") {
            guard part.find(word) is Some(j) else { continue }
            let context = part[(j - 55).max(0):(j + word.length() + 55).min(
                part.length(),
              )]
            if !avoid.any(t => context.contains(t)) {
              allowed = true
              break
            }
          }
          if !allowed {
            if example is Null {
              example = {
                "id": e.id,
                "blocked": true,
                "text": e.title[(i - 32).max(0):(i + word.length() + 48).min(
                  e.title.length(),
                )].to_owned(),
              }
            }
            continue
          }
        } else if avoid.any(t => e.title.contains(t)) {
          continue
        }
        count += 1
        if example is Null {
          let text = e.title[(i - 32).max(0):(i + word.length() + 48).min(
            e.title.length(),
          )].to_owned()
          example = {
            "id": e.id,
            "source": e.source,
            "at": e.available,
            "text": text,
          }
        }
      }
      if audit {
        rows.push({
          "term": word,
          "raw": raw,
          "usable": count,
          "example": example,
        })
      } else {
        rows.push({ "term": word, "n": count, "example": example })
      }
    }
    result[key] = Json::array(rows)
  }
  Json::object(result)
}

///|
async fn impact_search(
  index : String,
  requests : String,
  through : String,
  audit~ : Bool = false,
) -> Json {
  ignore(date(through))
  guard @json.parse(@fs.read_file(index).text())
    is { "summary": { "last": String(end), .. }, "events": items, .. } &&
    end == through &&
    @json.parse(@fs.read_file(requests).text()) is Array(queries) else {
    fail("Development only")
  }
  let events : Array[Event] = @json.from_json(items)
  guard events.all(e => {
    e.published <= e.available && e.available[:10].to_owned() <= through
  }) else {
    fail("Late version")
  }
  let rows : Array[Json] = []
  for row in queries {
    guard row is { "by": who, "request": q, .. } else { fail("Missing author") }
    rows.push({
      "by": who,
      "request": q,
      "evidence": impact_lookup(events, q, audit~),
    })
  }
  { "through": through, "results": rows }
}
