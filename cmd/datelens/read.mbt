///|
/// The calendar is a source allowlist, never a list of relevant pages.
/// An original signature date is a binding check, not an exact publication day.
#derive(FromJson, ToJson)
priv struct Filing {
  ticker : String
  issuer : String
  fiscal : Int32
  publicBy : Int32
  signed : String
}

///|
fn eligible(f : Filing, horizon : Int32) -> Bool {
  f.publicBy == horizon &&
  f.fiscal == horizon - 1 &&
  f.ticker.length() >= 2 &&
  f.ticker.iter().all(c => c is ('A'..<='Z')) &&
  !f.issuer.is_blank() &&
  !f.signed.is_blank() &&
  (
    f.signed.has_suffix(f.fiscal.to_string()) ||
    f.signed.has_suffix(horizon.to_string())
  )
}

///|
fn clean_page(raw : String) -> String {
  raw
  .replace_all(old="�", new=" ")
  .replace_all(old="\n", new=" ")
  .split(" ")
  .filter_map(s => if s.is_empty() { None } else { Some(s.to_owned()) })
  .join(" ")
}

///|
fn relevant(page : String, term : String) -> String? {
  let lower = page.to_lower()
  guard lower.find(term) is Some(i) else { return None }
  let start = if i < 255 { 0 } else { i - 255 }
  let end = if i + 455 > page.length() { page.length() } else { i + 455 }
  // Keep a complete local passage on the same physical page.
  let a = page[:start].rev_find(". ").map_or(0, p => p + 2)
  let b = page[end:].find(". ").map_or(page.length(), p => end + p + 1)
  Some(
    page[if start - a < 140 {
      a
    } else {
      start
    }:if b - end < 140 {
      b
    } else {
      end
    }].to_owned(),
  )
}

///|
async fn read_sources(
  root : String,
  year : Int32,
  data : Json,
  args : Array[String],
) -> Json {
  guard args is [calendar, .. rest] && rest.length() is (1..<=4) else {
    fail("Expected calendar and 1-4 terms")
  }
  let terms = rest.to_owned()
  let filings : Array[Filing] = @json.from_json(
    @json.parse(@fs.read_file(calendar).text()),
  )
  guard data is { "papers": rows, "year": Number(y, ..), .. } &&
    y.to_int() == year else {
    fail("Wrong slice")
  }
  let records : Array[Paper] = @json.from_json(rows)
  let evidence : Array[Json] = []
  let sources : Array[Json] = []
  let dir = root + "/filings/"
  @fs.mkdir(dir, recursive=true, allow_exist=true)
  let used = Set([])
  for term in terms {
    guard term.length() >= 2 && term.length() <= 48 else {
      fail("Invalid research term")
    }
    let mut n = 0
    for p in records {
      if p.title.to_lower().contains(term) && !used.contains(p.id) {
        evidence.push({
          "id": p.id,
          "year": p.published,
          "text": p.title,
          "orgs": p.orgs,
        })
        used.insert(p.id)
        n += 1
        if n == 12 {
          break
        }
      }
    }
  }
  for f in filings {
    if !eligible(f, year) {
      continue
    }
    let code = f.ticker
    let fy = f.fiscal
    let file = "\{code}_\{fy}.pdf"
    let url = "https://www.annualreports.com/HostedData/AnnualReportArchive/" +
      code[:1].to_owned().to_lower() +
      "/NASDAQ_" +
      file
    let sha = download(dir + file, url)
    let pdf = @shell.Cmd("pdftotext", ["-layout", dir + file, "-"]).output(
      max_output_bytes=9000000,
    )
    pdf.check()
    let pages = pdf
      .stdout()
      .split("\u000c")
      .map(s => clean_page(s.to_owned()))
      .to_array()
    guard pages.any(p => p.contains(f.signed)) &&
      pages.any(p => p.contains(f.issuer)) else {
      fail("Unverified period " + file)
    }
    sources.push({ "filing": ToJson::to_json(f), "url": url, "sha256": sha })
    // Round robin so one search or vendor cannot exhaust the other budgets.
    let mut n = 0
    for _ in 0..<10 {
      let before = n
      for term in terms {
        for i, page in pages {
          let id = "\{code}-\{fy}-p\{i+1}"
          if !used.contains(id) && relevant(page, term) is Some(text) {
            evidence.push({ "id": id, "year": f.publicBy, "text": text })
            n += 1
            used.insert(id)
            break
          }
        }
        if n >= 10 {
          break
        }
      }
      if n >= 10 || n == before {
        break
      }
    }
  }
  { "year": year, "sources": sources, "evidence": evidence }
}
