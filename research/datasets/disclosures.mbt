///|
priv struct Filing {
  code : String
  issuer : String
  title : String
  preview : String
  path : String
  date : String
}

///|
fn digits(s : String) -> Bool {
  !s.is_empty() && s.iter().all(c => c is ('0'..<='9'))
}

///|
fn unmark(s : String) -> String {
  s.replace_all(old="<em>", new="").replace_all(old="</em>", new="")
}

///|
/// Search results identify documents only. Never accept a host or URL from
/// the caller. In particular a code in the announcement title may be a peer.
fn filing_list(
  raw : String,
  issuer : String,
  form : String,
) -> Array[Filing] raise {
  let response = @json.parse(raw)
  if response is { "totalAnnouncement": 0, "announcements": Null | [], .. } {
    return []
  }
  guard response is { "announcements": Array(rows), .. } && !rows.is_empty() else {
    fail("Invalid disclosure index")
  }
  let result = []
  let seen = Set([])
  for row in rows {
    guard row
      is {
        "secName": String(name),
        "secCode": String(code),
        "announcementTitle": String(marked),
        "adjunctUrl": String(path),
        "announcementId": String(id),
        ..
      } &&
      code.length() == 6 &&
      digits(code) &&
      digits(id) &&
      path.split("/").to_array() is ["finalpage", day, file] &&
      valid_date(day.to_owned()) &&
      (file == id + ".PDF" || file == id + ".pdf") &&
      !seen.contains(id) else {
      continue
    }
    let title = unmark(marked)
    let label = unmark(name)
    if !issuer.is_empty() &&
      (if digits(issuer) { code != issuer } else { label != issuer }) {
      continue
    }
    if !form.is_empty() && !title.contains(form) {
      continue
    }
    if [
        "摘要", "英文", "取消", "提示性公告", "审计委员会", "公告的公告",
      ].any(t => title.contains(t)) ||
      (
        form == "年度报告" &&
        (
          title.contains("半年度") ||
          title.contains("董事会") ||
          title.contains("意见")
        )
      ) ||
      (form == "半年度报告" && title.contains("意见")) {
      continue
    }
    result.push(Filing::{
      code,
      issuer: label,
      title,
      preview: if row is { "announcementContent": String(s), .. } {
        unmark(s).replace_all(old=" ", new="")
      } else {
        ""
      },
      path,
      date: day.to_owned(),
    })
    seen.insert(id)
  }
  result
}

///|
fn disclosure_pdf() -> Feed {
  {
    name: "cninfo",
    revision: "v1",
    kind: "filing",
    prefix: "https://static.cninfo.com.cn/",
  }
}

///|
async fn public_pdf(url : String, pin? : String) -> Bytes {
  @async.sleep(450)
  let pdf = @shell.Cmd(
    "curl",
    ["--disable", "--globoff"] +
    (if pin is Some(p) { ["--resolve", p] } else { [] }) +
    [
      "--proto", "=https", "--fail", "--silent", "--compressed", "--connect-timeout",
      "6", "--max-time", "24", "--max-filesize", "24000000", url,
    ],
  ).output(max_output_bytes=24000000)
  pdf.check()
  let bytes = pdf.stdout_bytes()
  guard bytes.has_prefix(b"%PDF-") else { fail("Expected PDF") }
  bytes
}

///|
async fn filing_text(
  url : String,
  pin? : String,
  layout~ : Bool = false,
  header_of? : String,
) -> String {
  let bytes = public_pdf(url, pin?)
  let read = @shell.Cmd(
    "pdftotext",
    ["-layout", "-enc", "UTF-8", "-", "-"],
    stdin=Binary(bytes),
  ).output(timeout_ms=18000, max_output_bytes=12000000)
  read.check()
  if header_of is Some(hash) {
    guard digest(read.stdout()) == hash else { fail("PDF text has changed") }
    return cover_header(bytes)
  }
  if layout {
    let text = read.stdout()
    guard text.trim().length() > 70 else { fail("No readable PDF text") }
    return text
  }
  let text = read
    .stdout()
    .replace_all(old=" ", new="")
    .replace_all(old="\t", new="")
    .replace_all(old="\r", new="")
  guard text.trim().length() > 70 else { fail("No readable PDF text") }
  text
}

///|
/// Keep PDF page breaks. Prefer windows with several distinct terms. A hit
/// for a technical term alone does not identify the factory or the customer.
fn passages(text : String, terms : Array[String]) -> Array[Json] {
  let candidates : Array[(Int32, Int32, String)] = []
  for page, block in text.split("\u{000c}").to_array() {
    let body = block.to_owned().replace_all(old="\n", new="")
    let mut best = 0
    let mut fragment = ""
    for term in terms {
      if body.find(term) is Some(pos) {
        let s = body[(pos - 120).max(0):(pos + 200).min(body.length())].to_owned()
        let mut score = 0
        for i, t in terms {
          if s.contains(t) {
            score += if i == 0 { 5 } else { 2 }
          }
        }
        if score > best {
          best = score
          fragment = s
        }
      }
    }
    if best > 0 {
      candidates.push((best, page + 1, fragment))
    }
  }
  candidates.sort_by((a, b) => {
    if a.0 == b.0 {
      a.1.compare(b.1)
    } else {
      b.0.compare(a.0)
    }
  })
  [
    for (_, page, text) in candidates[:candidates.length().min(4)] => {
      let j : Json = { "page": page, "text": text }
      j
    }
  ]
}

///|
/// Concurrent readers sometimes encounter the same PDF through different
/// searches. Wait only for another local capture, never retry a blocked URL.
async fn shared_capture(
  feed : Feed,
  cache : String,
  url : String,
  offline : Bool,
  fetch : async (String) -> String,
) -> String {
  for i in 0..<12 {
    try feed.capture(cache, url, offline, fetch) catch {
      e => {
        if offline || !e.to_string().contains("Capture in progress") {
          raise e
        }
        @async.sleep(150 + i * 80)
        continue
      }
    } noraise {
      raw => return raw
    }
  }
  feed.capture(cache, url, offline, fetch)
}

///|
/// Discover filings by issuer and title, or search across issuers. Return
/// source pages with their own digests, and keep failed reads separate.
/// ```moonbit nocheck
/// let packet = @datasets.disclosures(cache, "2026-12-19", query, true)
/// ```
pub async fn disclosures(
  root : String,
  epoch : String,
  query : Json,
  offline : Bool,
) -> Json {
  guard valid_date(epoch) &&
    query
    is { "issuer": String(issuer), "form": String(form), "terms": words, .. } else {
    fail("Expected cache date and issuer, form, terms")
  }
  let terms : Array[String] = @json.from_json(words)
  guard terms.length() is (1..<=8) &&
    terms.iter().all(t => t.trim().length() is (2..<=32)) &&
    issuer.length() <= 36 &&
    form.length() is (2..<=32) else {
    fail("Invalid disclosure search terms")
  }
  let topic = issuer.is_empty()
  // A prospectus usually has no year in its title. In contrast, the year
  // in an annual report is the fiscal year, not its publication year.
  let dated = !topic &&
    form.length() >= 7 &&
    digits(form[:4].to_owned()) &&
    form[4:5] == "年" &&
    !form.contains("年度报告")
  let keyword = if dated { form[5:].to_owned() } else { form }
  let key = if topic { form } else { issuer + " " + keyword }
  let url = if topic {
    "https://www.cninfo.com.cn/new/fulltextSearch/full"
  } else {
    "https://www.cninfo.com.cn/new/hisAnnouncement/query"
  }
  let index : Feed = {
    name: "cninfo",
    revision: "v1",
    kind: "index",
    prefix: "https://www.cninfo.com.cn/new/",
  }
  let cache = root + "/disclosures"
  let title = if topic { "" } else { keyword }
  let failures : Array[String] = []
  let raw = shared_capture(
    index,
    cache,
    url + "/" + epoch + "/" + digest(key),
    offline,
    async fn(_) {
      let data = if topic {
        "isfulltext=true&sortName=nothing&sortType=desc&pageNum=1&pageSize=40"
      } else {
        "column=szse&pageNum=1&pageSize=40&tabName=fulltext&isHLtitle=false"
      }
      let s = public_read([
        url,
        "-d",
        data,
        "--data-urlencode",
        "searchkey=" + key,
      ])
      ignore(filing_list(s, issuer, title))
      s
    },
  ) catch {
    e => {
      if !digits(issuer) || issuer.length() != 6 {
        raise e
      }
      failures.push(url)
      ""
    }
  }
  let primary = if raw.is_empty() {
    []
  } else {
    filing_list(raw, issuer, title).filter(f => !dated || f.date[:4] == form[:4])
  }
  let (endpoint, hash, rows) = if primary.is_empty() &&
    digits(issuer) &&
    issuer.length() == 6 {
    alternate_index(cache, epoch, issuer, form, offline)
  } else {
    (url, digest(raw), primary)
  }
  let feed : Feed = if endpoint == url {
    disclosure_pdf()
  } else {
    {
      name: "eastmoney",
      revision: "v1",
      kind: "filing",
      prefix: "https://pdf.dfcfw.com/pdf/",
    }
  }
  let documents : Array[Json] = []
  let seen = Set([])
  let mut attempts = 0
  let retry = query is { "focus": "facility-retry", .. } && topic
  let facilities = retry || query is { "focus": "facility", .. }
  let ranked = if facilities && topic {
    facility_order(rows, form, retry~)
  } else {
    rows
  }
  for filing in ranked {
    if attempts >= 3 || documents.length() >= 2 {
      break
    }
    if topic && seen.contains(filing.code) {
      continue
    }
    let link = feed.prefix + filing.path
    attempts += 1
    let text = shared_capture(feed, cache, link, offline, async fn(url) {
      filing_text(url)
    }) catch {
      _ => {
        failures.push(link)
        continue
      }
    }
    let slices = if facilities {
      facility_windows(text, if topic { form } else { "" }, terms)
    } else {
      passages(text, terms)
    }
    if slices.is_empty() {
      continue
    }
    seen.insert(filing.code)
    documents.push({
      "code": filing.code,
      "issuer": filing.issuer,
      "title": filing.title,
      "date": filing.date,
      "url": link,
      "digest": digest(text),
      "passages": slices,
    })
  }
  {
    "index": endpoint,
    "query": key,
    "epoch": epoch,
    "matches": rows.length(),
    "index_digest": hash,
    "attempts": attempts,
    "failures": failures,
    "documents": documents,
  }
}
