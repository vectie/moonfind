///|
async fn public_read(args : Array[String]) -> String {
  @async.sleep(420)
  let r = @shell.Cmd(
    "curl",
    [
      "--disable", "--proto", "=https", "--silent", "--fail", "--compressed", "--connect-timeout",
      "6", "--max-time", "18", "--max-filesize", "2000000", "--user-agent", "MoonFind/0.1 (+https://github.com/vectie/moonfind)",
    ] +
    args,
  ).output(max_output_bytes=2100000)
  r.check()
  r.stdout()
}

///|
/// Title index entries are useful for comparing samples before spending
/// requests on detail pages. A listing alone does not identify a supplier.
#derive(ToJson, FromJson)
pub(all) struct AwardListing {
  id : String
  title : String
  day : String
  region : String
  url : String
}

///|
fn valid_title_term(term : String) -> Bool {
  term.length() is (2..<=32) &&
  term
  .iter()
  .all(c => c is ('一'..<='鿿' | 'A'..<='Z' | 'a'..<='z' | '0'..<='9'))
}

///|
pub async fn award_page(
  root : String,
  start : String,
  end : String,
  term : String,
  page : Int32,
  frozen : Bool,
) -> (Array[AwardListing], Json) {
  guard valid_date(start) &&
    valid_date(end) &&
    start <= end &&
    page is (1..<=50) &&
    valid_title_term(term) else {
    fail("Invalid national search bounds")
  }
  let feed = national_feed()
  let index : Feed = {
    name: "index",
    revision: "v1",
    kind: "index",
    prefix: "https://www.ggzy.gov.cn/information/pubTradingInfo/",
  }
  let cache = root + "/national"
  let records = []
  let seen = Set([])
  let params = "DEAL_CLASSIFY=02&DEAL_STAGE=0202&DEAL_TIME=06&TIMEBEGIN=\{start}&TIMEEND=\{end}&PAGENUMBER=\{page}"
  let url = index.prefix + "getTradList"
  let raw = index.capture(
    cache,
    url + "/" + digest(params + "|" + term),
    frozen,
    async fn(_) {
      public_read([url, "-d", params, "--data-urlencode", "FINDTXT=" + term])
    },
  )
  guard @json.parse(raw)
    is {
      "code": 200,
      "data": { "total": total, "records": Array(rows), .. },
      ..
    } &&
    rows.length() <= 50 else {
    fail("Invalid national award index")
  }
  let count : Json = {
    "term": term,
    "total": total,
    "returned": rows.length(),
    "sha256": digest(raw),
  }
  for row in rows {
    guard row
      is {
        "id": String(id),
        "title": String(title),
        "publishTime": String(day),
        "provinceText": String(region),
        "informationType": "0202",
        "url": String(path),
        ..
      } &&
      path.strip_prefix("/information/deal/html/a/") is Some(tail) &&
      valid_date(day) &&
      day >= start &&
      day <= end else {
      fail("Unrecognized national result")
    }
    let link = feed.prefix + tail.to_owned()
    guard valid_award_url(link, id, day) else {
      fail("Mismatched national detail")
    }
    if seen.contains(id) {
      continue
    }
    seen.insert(id)
    records.push(AwardListing::{ id, title, day, region, url: link, })
  }
  (records, count)
}

///|
pub async fn AwardListing::read(
  self : AwardListing,
  root : String,
  frozen : Bool,
) -> String {
  guard valid_award_url(self.url, self.id, self.day) else {
    fail("Invalid result URL")
  }
  national_feed().capture(root + "/national", self.url, frozen, async fn(u) {
    public_read([u])
  })
}

///|
pub fn AwardListing::parse(self : AwardListing, html : String) -> Row raise {
  parse_award(html, self.id, self.title, self.day, self.url, self.region)
}

///|
/// Read one bounded national results page per title term. Cache both search
/// responses and detail pages. Fail transport errors, count unsupported layouts.
pub async fn collect_awards(
  root : String,
  start : String,
  end : String,
  terms : Array[String],
  page : Int32,
  frozen : Bool,
) -> (Dataset, Json) {
  guard terms.length() is (1..<=8) && terms.iter().all(valid_title_term) else {
    fail("Invalid national search bounds")
  }
  let feed = national_feed()
  let counts = []
  let records = []
  let seen = Set([])
  let rejected : Array[String] = []
  for term in terms {
    let (listings, count) = award_page(root, start, end, term, page, frozen)
    counts.push(count)
    for entry in listings {
      if seen.contains(entry.id) {
        continue
      }
      seen.insert(entry.id)
      let html = entry.read(root, frozen)
      let award = entry.parse(html) catch {
        _ => {
          rejected.push(entry.id)
          continue
        }
      }
      records.push(award)
    }
  }
  let data : Dataset = {
    contract: "moonfind.dataset.v1",
    name: "national-awards",
    scope: "cn",
    as_of: end,
    feeds: [feed],
    records,
  }
  let report : Json = {
    "version": data.version(),
    "start": start,
    "end": end,
    "page": page,
    "queries": counts,
    "distinct": seen.length(),
    "parsed": records.length(),
    "unsupported": rejected,
  }
  (data, report)
}

///|
fn reviewed_feed() -> Feed {
  {
    name: "reviewed",
    kind: "reviewed_award",
    revision: "ccgp-card-v1",
    prefix: "https://www.ccgp.gov.cn/cggg/",
  }
}

///|
#derive(FromJson, ToJson)
priv struct Card {
  id : String
  date : String
  project : String
  title : String
  url : String
  award : Award
}

///|
fn valid_card_url(url : String, id : String, date : String) -> Bool {
  guard url.strip_prefix(reviewed_feed().prefix) is Some(path) &&
    path.split("/").to_array()
    is ["zygg" | "dfgg", "zbgg" | "cjgg", month, file] else {
    return false
  }
  let ymd = date.replace_all(old="-", new="")
  id.length() is (6..<=12) &&
  id.iter().all(c => c is ('0'..<='9')) &&
  month == ymd[:6] &&
  file == ("t" + ymd + "_" + id + ".htm")[:]
}

///|
/// A reviewed transcription has its own digest and never impersonates a page capture.
pub fn reviewed_awards(day : String, cards : Json) -> Dataset raise {
  let items : Array[Card] = @json.from_json(cards)
  guard ToJson::to_json(items) == cards else { fail("Unexpected card fields") }
  let records = []
  for c in items {
    guard valid_date(c.date) &&
      valid_card_url(c.url, c.id, c.date) &&
      clean_field(c.project, 128) &&
      (c.title.has_suffix("中标公告") || c.title.has_suffix("成交公告")) else {
      fail("Invalid reviewed notice")
    }
    records.push(Row::{
      id: c.id,
      kind: "reviewed_award",
      source_id: c.project,
      title: c.title,
      url: c.url,
      published_on: c.date,
      excerpt: c.award.excerpt(),
      sha256: digest(ToJson::to_json(c).stringify()),
    })
  }
  let d : Dataset = {
    contract: "moonfind.dataset.v1",
    name: "reviewed-awards",
    scope: "cn",
    as_of: day,
    feeds: [reviewed_feed()],
    records,
  }
  ignore(d.version())
  d
}
