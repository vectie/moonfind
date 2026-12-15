///|
#derive(ToJson)
priv struct Release {
  channel : String
  url : String
  listed : String
  published : Int64
  digest : String
}

///|
fn between(s : String, left : String, right : String) -> String raise {
  guard s.find(left) is Some(i) else { fail("Missing " + left) }
  let tail = s[i + left.length():]
  guard tail.find(right) is Some(j) else { fail("Missing " + right) }
  tail[:j].trim().to_owned()
}

///|
fn num(s : StringView) -> Int32 raise {
  guard s.iter().all(c => c is ('0'..<='9')) else {
    fail("Non-numeric timestamp")
  }
  @string.parse_int(s.to_owned())
}

///|
/// NBS and HKEX display local minutes in the same UTC+8 offset.
fn published(s : String, hongkong : Bool) -> Int64 raise {
  guard s.length() == 16 && s[10:11] == " "[:] && s[13:14] == ":"[:] else {
    fail("No release clock")
  }
  let day = if hongkong {
    guard s[2:3] == "/"[:] && s[5:6] == "/"[:] else {
      fail("Bad disclosure date")
    }
    num(s[6:10]) * 10000 + num(s[3:5]) * 100 + num(s[:2])
  } else {
    guard s[4:5] == "/"[:] && s[7:8] == "/"[:] else {
      fail("Bad publication date")
    }
    num(s[:4]) * 10000 + num(s[5:7]) * 100 + num(s[8:10])
  }
  epoch(day, num(s[11:13]) * 10000 + num(s[14:16]) * 100)
}

///|
async fn page(root : String, url : String, refresh : Bool) -> String {
  // A partial current quarter must not become a sealed historical page.
  let path = root +
    "/" +
    sha(url) +
    (if refresh && !url.has_prefix(NBS) { ".open" } else { ".page" })
  if !refresh && @fs.exists(path) {
    let saved = @fs.read_file(path).text()
    if !saved.contains("Please enable JavaScript") {
      return saved
    }
  }
  @async.sleep(if url.has_prefix(NBS) { 1450 } else { 600 })
  let raw = fetch(url)
  guard raw.contains("</html>") && !raw.contains("Please enable JavaScript") else {
    fail("Unavailable page " + url)
  }
  @fs.write_file(
    path + ".part",
    raw,
    create_mode=CreateOrTruncate,
    permission=0o600,
  )
  @fs.rename(path + ".part", path, replace=true)
  raw
}

///|
fn disclosure_page(raw : String, channel : String) -> Array[Release]? raise {
  let total = @string.parse_int(between(raw, "Total records found:", "</div>"))
  let parts = raw.split("Release Time: </span>").collect()
  if total > 100 {
    return None
  }
  guard total == parts.length() - 1 && total > 0 else {
    fail("HKEX title page incomplete")
  }
  let releases = []
  for part in parts[1:] {
    let row = part.to_owned()
    let listed = between(row, "", "</td>")
    let link = between(row, "href=\"", "\"")
    guard link.has_prefix("/listedco/listconews/") else {
      fail("Unexpected HKEX link " + link)
    }
    let notice = row.contains("class=\"headline\">Announcements and Notices")
    let title = between(row, "target=\"_blank\">", "</a>").to_lower()
    let volume = title.contains("sales volume") ||
      title.contains("delivery update") ||
      title.contains("deliveries") ||
      title.contains("delivery data") ||
      title.contains("production and sales")
    if link.has_suffix(".pdf") && notice && (channel != "sales" || volume) {
      releases.push({
        channel,
        url: "https://www1.hkexnews.hk" + link,
        listed,
        published: published(listed, true),
        digest: sha(link + " " + listed + " " + channel),
      })
    }
  }
  Some(releases)
}

///|
fn iso(y : Int32, m : Int32, d : Int32) -> String {
  (10000 * y + 100 * m + d).to_string()
}

///|
async fn hk(
  root : String,
  code : String,
  channel : String,
  today : String,
) -> Array[Release] {
  let directory = @json.parse(page_directory(root))
  guard directory is Array(stocks) else { fail("No securities list") }
  let mut sid = ""
  for item in stocks {
    if item is { "i": Number(i, ..), "c": String(k), .. } && k == code {
      sid = i.to_int().to_string()
    }
  }
  guard !sid.is_empty() else { fail("Unknown issuer") }
  let out = []
  let base = "https://www1.hkexnews.hk/search/titlesearch.xhtml?category=0&lang=EN&market=SEHK&stockId=" +
    sid
  for y in 2024..<(num(today[:4]) + 1) {
    for m in [1, 4, 7, 10] {
      let start = iso(y, m, 1)
      if start > today {
        break
      }
      let end = iso(y, m + 2, if m is (1 | 10) { 31 } else { 30 })
      let through = if end > today { today } else { end }
      let url = base + "&from=" + start + "&to=" + through
      let raw = page(root, url, through == today)
      if disclosure_page(raw, channel) is Some(records) {
        out.append(records)
      } else {
        for month in m..<(m + 3) {
          let dt = @time.PlainDateTime::of(y, month, 1)
          let first = iso(y, month, 1)
          if first > today {
            break
          }
          let last = iso(y, month, dt.days_in_month())
          let fin = if last > today { today } else { last }
          let monthly = page(
            root,
            base + "&from=" + first + "&to=" + fin,
            fin == today,
          )
          guard disclosure_page(monthly, channel) is Some(subset) else {
            fail("Truncated month " + first)
          }
          out.append(subset)
        }
      }
    }
  }
  out
}

///|
async fn page_directory(root : String) -> String {
  let url = "https://www.hkexnews.hk/ncms/script/eds/activestock_sehk_e.json"
  let path = root + "/directory"
  if @fs.exists(path) {
    return @fs.read_file(path).text()
  }
  let text = fetch(url)
  guard @json.parse(text) is Array(_) else { fail("Missing listed issuers") }
  @fs.write_file(path, text, permission=0o600)
  text
}

///|
const NBS = "https://www.stats.gov.cn/sj/zxfb/"

///|
fn category(name : String) -> String? {
  if name.contains("流通领域重要生产资料市场价格变动") {
    Some("materials")
  } else if name.contains("工业生产者出厂价格") ||
    name.contains("规模以上工业增加值") ||
    name.contains("中国采购经理指数运行情况") ||
    name.contains("规模以上工业企业利润") ||
    name.contains("能源生产情况") {
    Some("industry")
  } else {
    None
  }
}

///|
async fn industry(root : String, today : String) -> Array[Release] {
  let out = []
  let seen = Set([])
  let mut done = false
  for i in 0..<90 {
    let url = NBS + (if i == 0 { "" } else { "index_\{i}.html" })
    let raw = page(root, url, true)
    let links = raw.split("<a class=\"fl pc_1600\" href=\"./").collect()
    guard links.length() > 1 else { fail("No NBS index " + url) }
    for piece in links[1:] {
      let row = piece.to_owned()
      let href = between(row, "", "\"")
      guard href.length() >= 17 &&
        href[6:8] == "/t"[:] &&
        href.has_suffix(".html") &&
        href.iter().all(c => c is ('a'..<='z' | '0'..<='9' | '/' | '_' | '.')) &&
        !href.contains("..") else {
        fail("Unexpected NBS item " + href)
      }
      if href[8:16] < "20240101"[:] {
        done = true
        break
      }
      let name = between(row, "title='", "'")
      guard category(name) is Some(channel) && !seen.contains(href) else {
        continue
      }
      seen.insert(href)
      let link = NBS + href
      let doc = page(root, link, false)
      let listed = between(doc, "name=\"PubDate\" content=\"", "\"")
      out.push({
        channel,
        url: link,
        listed,
        published: published(listed, false),
        digest: sha(doc),
      })
    }
    if done {
      break
    }
  }
  guard done && out.length() > 100 else {
    fail("No complete industry archive as of " + today)
  }
  out
}

///|
pub async fn index(root : String, source : String) -> String {
  @fs.mkdir(root, recursive=true, allow_exist=true, permission=0o700)
  let now = @async.now() / 1000L
  let t = @time.PlainDateTime::from_unix_second(
    now + 28800L,
    0,
    @time.utc_offset,
  )
  let today = iso(t.year(), t.month(), t.day())
  let events = match source {
    "bank" => hk(root, "01398", "bank", today)
    "auto" => hk(root, "01211", "auto", today)
    "sales" => {
      let records = hk(root, "00175", "sales", today)
      records.append(hk(root, "02015", "sales", today))
      records.append(hk(root, "02333", "sales", today))
      records
    }
    "industry" => industry(root, today)
    _ => fail("Use bank, auto, sales or industry")
  }
  let file = root + "/" + source + ".json"
  let seen = Set([])
  for item in events {
    guard item.published <= now && !seen.contains(item.url) else {
      fail("Future or duplicate release " + item.url)
    }
    seen.insert(item.url)
  }
  let prior : Map[String, String] = Map([])
  if @fs.exists(file) {
    guard @json.parse(@fs.read_file(file).text(), reject_duplicate_keys=true)
      is {
        "schema": "moonfind.events.v1",
        "source": String(which),
        "events": Array(old),
        ..
      } &&
      which == source else {
      fail("Changed source")
    }
    for row in old {
      guard row is { "url": String(url), "digest": String(hash), .. } else {
        fail("Corrupt event index")
      }
      prior[url] = hash
    }
  }
  let added = events.filter(e => !prior.contains(e.url)).map(e => e.url)
  let changed = events
    .filter(e => prior.contains(e.url) && prior[e.url] != e.digest)
    .map(e => e.url)
  let missing = prior.keys().filter(k => !seen.contains(k)).collect()
  guard missing.is_empty() else {
    fail(
      "A previously indexed release disappeared. Preserve the old catalog for review.",
    )
  }
  let result : Json = {
    "schema": "moonfind.events.v1",
    "checked": now.to_int(),
    "source": source,
    "events": events,
    "added": added,
    "changed": changed,
  }
  @fs.write_file(
    file + ".part",
    result.stringify(),
    permission=0o600,
    create_mode=CreateOrTruncate,
  )
  @fs.rename(file + ".part", file, replace=true)
  result.stringify()
}

///|
/// Foreground only. A feed failure cannot silently change a zero into an
/// observation. Snapshots are kept in daily directories for offline review.
pub async fn follow(root : String) -> Unit {
  let mut next = 0L
  for ;; {
    let now = @async.now() / 1000L
    if now >= next {
      next = now + 21600L
      for feed in ["bank", "auto", "sales"] {
        let report = index(root, feed) catch {
          _ => {
            println(feed + " unavailable")
            continue
          }
        }
        if @json.parse(report) is { "added": Array(a), "changed": Array(b), .. } {
          println("\{feed}: +\{a.length()} ~\{b.length()}")
        }
      }
    }
    let t = @time.PlainDateTime::from_unix_second(
      @async.now() / 1000L + 28800L,
      0,
      @time.utc_offset,
    )
    if session(@async.now() / 1000L) {
      let directory = root + "/depth-" + iso(t.year(), t.month(), t.day())
      pulse(directory, "1") catch {
        _ => println("quotes unavailable")
      }
    }
    @async.sleep(60000)
  }
}
