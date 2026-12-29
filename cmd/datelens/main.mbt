///|
/// Only records which were both published and registered by the horizon.
/// Keep modern citation counts, index order, related works and abstracts out.
#derive(ToJson, FromJson)
priv struct Paper {
  id : String
  title : String
  orgs : Array[String]
  published : Int32
  deposited : Int32
}

///|
fn date_year(x : Json) -> Int32? {
  guard x is { "date-parts": [[Number(n, ..), ..], ..], .. } &&
    n >= 1900 &&
    n.to_int().to_double() == n else {
    return None
  }
  Some(n.to_int())
}

///|
fn paper(x : Json, year : Int32, topic : String) -> Paper? {
  guard x
    is {
      "DOI": String(id),
      "title": [String(title), ..],
      "published": p,
      "created": d,
      ..
    } &&
    date_year(p) is Some(published) &&
    date_year(d) is Some(deposited) &&
    published == year &&
    deposited <= year &&
    id.has_prefix("10.1117/") &&
    title.to_lower().contains(topic) else {
    return None
  }
  let orgs = []
  if x is { "author": Array(authors), .. } {
    for author in authors {
      if author is { "affiliation": Array(names), .. } {
        for v in names {
          if v is { "name": String(name), .. } &&
            !name.is_blank() &&
            !orgs.contains(name) {
            orgs.push(name)
          }
        }
      }
    }
  }
  Some({ id, title, orgs, published, deposited, })
}

///|
fn fingerprint(b : Bytes) -> String {
  @crypto.bytes_to_hex_string(@crypto.sha256(b))
}

///|
async fn download(path : String, url : String) -> String {
  if !@fs.exists(path) {
    let r = @shell.Cmd("curl", [
      "--disable",
      "-fsSL",
      "--proto",
      "=https",
      "--compressed",
      "--max-time",
      "300",
      "--retry",
      "2",
      "--max-filesize",
      "45000000",
      "--output",
      path + ".part",
      url,
    ]).output()
    r.check()
    @fs.rename(path + ".part", path)
  }
  fingerprint(@fs.read_file(path).binary())
}

///|
async fn papers(root : String, year : Int32, topic : String) -> Json {
  let url = "https://api.crossref.org/works?query.title=\{topic}&filter=prefix:10.1117,from-pub-date:\{year}-01-01,until-pub-date:\{year}-12-31,until-created-date:\{year}-12-31&rows=1000&select=DOI,title,author,created,published"
  let path = root + "/\{topic}-\{year}.json"
  let raw = download(path, url)
  guard @json.parse(@fs.read_file(path).text())
    is {
      "message": { "items": Array(items), "total-results": Number(n, ..), .. },
      ..
    } &&
    n.to_int() == items.length() &&
    n > 0 else {
    fail("Incomplete Crossref window")
  }
  let index : Map[String, Paper] = Map([])
  for x in items {
    if paper(x, year, topic) is Some(p) {
      index[p.id] = p
    }
  }
  let out = index.values().to_array()
  out.sort_by((a, b) => a.id.compare(b.id))
  guard !out.is_empty() else { fail("No eligible titles") }
  { "year": year, "url": url, "raw": raw, "papers": ToJson::to_json(out) }
}

///|
async fn main {
  guard @env.args()[1:].to_owned() is [mode, root, y, topic, .. terms] &&
    topic.length() >= 3 &&
    topic.iter().all(c => c is ('a'..<='z')) else {
    fail("datelens titles|read CACHE YEAR TOPIC [terms...]")
  }
  let year = @string.parse_int(y)
  guard year >= 1900 && year <= 2100 else { fail("Bad horizon") }
  @fs.mkdir(root, recursive=true, allow_exist=true)
  let data = papers(root, year, topic)
  match mode {
    "titles" => println(data.stringify())
    "read" =>
      println(read_sources(root, year, data, terms.to_owned()).stringify())
    _ => fail("Expected titles or read")
  }
}
