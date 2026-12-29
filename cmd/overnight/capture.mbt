///|
fn digest(s : String) -> String {
  @crypto.bytes_to_hex_string(@crypto.sha256(@utf8.encode(s)))
}

///|
fn date(s : String) -> @time.PlainDateTime raise {
  guard s.length() == 10 && s[4] == '-' && s[7] == '-' else { fail("Bad date") }
  @time.PlainDateTime::of(
    @string.parse_int(s[:4].to_owned()),
    @string.parse_int(s[5:7].to_owned()),
    @string.parse_int(s[8:].to_owned()),
  )
}

///|
async fn save(f : String, s : String) -> Unit {
  @fs.write_file(f + ".tmp", s, create_mode=CreateOrTruncate, permission=0o600)
  @fs.rename(f + ".tmp", f, replace=true)
}

///|
fn entries(data : Json) -> Array[Json] raise {
  match data {
    { "data": Array(a), "hits": Number(_), .. } => a
    { "result": { "data": Array(a), "pages": Number(_), .. }, .. } => a
    { "data": { "list": Array(a), .. }, .. } => a
    { "result": { "data": { "feed": { "list": Array(a), .. }, .. }, .. }, .. } if !a.is_empty() =>
      a
    _ => fail("Invalid publisher response")
  }
}

///|
async fn pull(root : String, url : String) -> Json {
  let path = root + "/" + digest(url) + ".json"
  if @fs.exists(path) {
    return @json.parse(@fs.read_file(path).text())
  }
  @async.sleep(230)
  let r = @shell.Cmd("curl", [
    "--disable",
    "--proto",
    "=https",
    "--fail",
    "--silent",
    "--show-error",
    "--compressed",
    "--connect-timeout",
    "6",
    "--max-time",
    "20",
    "--retry",
    "4",
    "--retry-all-errors",
    "--max-filesize",
    "4000000",
    "--user-agent",
    "MoonFind/0.1 (+https://github.com/vectie/moonfind)",
    "--output",
    path + ".download",
    url,
  ]).output(max_output_bytes=4000000)
  r.check() catch {
    _ => fail(url + " " + r.stderr())
  }
  let raw = @fs.read_file(path + ".download").text()
  @fs.remove(path + ".download")
  let data = @json.parse(raw) catch { e => fail(url + " " + e.to_string()) }
  ignore(entries(data))
  save(path, raw)
  data
}

///|
fn notice_url(day : String, page : Int32) -> String {
  "https://np-anotice-stock.eastmoney.com/api/security/ann?sr=-1&page_size=100&page_index=\{page}&ann_type=A&client_source=web&f_node=0&s_node=0&begin_time=" +
  day +
  "&end_time=" +
  day
}

///|
/// Index dates are only retrieval keys. Visibility is determined separately.
async fn notices(root : String, first : String, last : String) -> Unit {
  let mut d = date(first)
  while true {
    let day = d.to_string()[:10].to_owned()
    if day > last {
      break
    }
    let data = pull(root, notice_url(day, 1))
    guard data is { "data": { "total_hits": Number(n, ..), .. }, .. } else {
      fail("No publisher count")
    }
    let pages = (n.to_int() + 99) / 100
    let mut count = 0
    for i in 1..<(pages + 1) {
      let page = pull(root, notice_url(day, i))
      count += entries(page).length()
    }
    guard count == n.to_int() else {
      fail("Incomplete issue " + day + " \{count}/\{n}")
    }
    println(day + " \{count}")
    d = d.add_days(1L)
  }
}

///|
fn wire_url(tag : String, page : Int32) -> String {
  "https://zhibo.sina.com.cn/api/zhibo/feed?zhibo_id=152&page_size=100&page=\{page}&dire=f&dpc=1&tag_id=" +
  tag
}

///|
async fn wire(root : String, since : String, tag : String) -> Unit {
  guard tag is ("1" | "2" | "7" | "9" | "4") else { fail("Unknown topic") }
  for i in 1..<=100 {
    let data = entries(pull(root, wire_url(tag, i)))
    guard data.last() is Some({ "create_time": String(t), .. }) else {
      fail("Missing publication")
    }
    println("\{tag} \{i} \{t}")
    if t[:10].to_owned() < since {
      return
    }
  }
  fail("Wire history truncated")
}

///|
async fn main {
  match @env.args()[1:] {
    ["economic-index", base, added, forecasts, output] =>
      economic_index(base, added, forecasts, output)
    ["economic-search", index, requests, through] =>
      println(economic_search(index, requests, through).stringify())
    ["business", root, index, output] =>
      articles(root, index, output, extra=true)
    ["follow", root, index, plans, output] =>
      articles(root, index, output, follow=plans)
    ["expectations", root, from, through, output] =>
      expectations(root, from, through, output)
    ["articles", root, index, output] => articles(root, index, output)
    ["impact-index", root, base, pages, output] =>
      impact_index(root, base, pages, output)
    ["impact-search", index, requests, through] =>
      println(impact_search(index, requests, through).stringify())
    ["impact-audit", index, requests, through] =>
      println(impact_search(index, requests, through, audit=true).stringify())
    ["capture", root, source, first, last] => {
      @fs.mkdir(root, recursive=true, allow_exist=true, permission=0o700)
      ignore(date(first))
      ignore(date(last))
      if source == "ann" {
        notices(root, first, last)
      } else {
        wire(root, first, source)
      }
    }
    ["index", root, first, last, output] => catalog(root, first, last, output)
    ["search", index, requests, through] =>
      println(lookup(index, requests, through).stringify())
    _ => fail("Expected capture, index or search")
  }
}
