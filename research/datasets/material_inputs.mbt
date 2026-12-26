///|
/// A row is a source window, never text supplied by a reviewer. Only the
/// fixed transport resolves an API record to a downloadable document.
priv struct Material {
  kind : String
  url : String
  title : String
  issuer : String
  code : String
  date : String
  hash : String
  page : Int32
  text : String
}

///|
fn Material::label(m : Material) -> String {
  "[" + m.kind + "] " + m.text
}

///|
fn source_fold(s : String) -> String {
  s
  .to_lower()
  .replace_all(old=" ", new="")
  .replace_all(old="\n", new="")
  .replace_all(old="\t", new="")
}

///|
fn material_rank(s : String, q : Request) -> Int32 {
  let v = source_fold(s)
  let mut score = 0
  for term in q.terms {
    if v.contains(source_fold(term)) {
      score += 2
    }
  }
  if !q.topic.is_empty() && v.contains(source_fold(q.topic)) {
    score += 9
  }
  score
}

///|
fn api_rows(
  raw : String,
  code : String,
  preview~ : Bool = false,
) -> Array[Material] raise {
  let cn = @json.parse(raw) is { "announcements": Array(_) | Null, .. }
  let files = if cn {
    filing_list(raw, code, "")
  } else {
    issuer_rows(raw, code, "")
  }
  let hash = digest(raw)
  files.map(f => {
    let prefix = if cn {
      disclosure_pdf().prefix
    } else {
      "https://pdf.dfcfw.com/pdf/"
    }
    let record : Json = if cn {
      { "secCode": f.code, "announcementTitle": f.title, "adjunctUrl": f.path }
    } else {
      { "stock_code": f.code, "title": f.title, "notice_date": f.date }
    }
    if preview && record is Object(o) {
      o["preview"] = Json(f.preview[:f.preview.length().min(260)].to_owned())
    }
    Material::{
      kind: "API",
      url: prefix + f.path,
      title: f.title,
      issuer: f.issuer,
      code: f.code,
      date: f.date,
      hash,
      page: 0,
      text: record.stringify(),
    }
  })
}

///|
async fn query_index(
  cache : String,
  day : String,
  q : Request,
  trials : Array[Json],
) -> Array[Material] {
  let url = "https://www.cninfo.com.cn/new/fulltextSearch/full"
  let feed : Feed = {
    name: "cninfo",
    revision: "v1",
    kind: "index",
    prefix: "https://www.cninfo.com.cn/new/",
  }
  let key = if q.issuer.is_empty() { q.topic } else { q.issuer + " " + q.topic }
  let live = shared_capture(
    feed,
    cache,
    url + "/" + day + "/research/" + digest(key),
    false,
    async fn(_) {
      let raw = public_read([
        url,
        "-d",
        "isfulltext=true&sortName=nothing&sortType=desc&pageNum=1&pageSize=40",
        "--data-urlencode",
        "searchkey=" + key,
      ])
      ignore(api_rows(raw, q.issuer))
      raw
    },
  ) catch {
    _ => ""
  }
  let batch = if live.is_empty() {
    []
  } else {
    api_rows(live, q.issuer, preview=q.kind == "批量查证")
  }
  trials.push({
    "url": url,
    "status": if live.is_empty() {
      "接口读取失败"
    } else {
      "已查接口"
    },
    "rows": batch.length(),
    "query": key,
    "digest": digest(live),
  })
  batch
}

///|
/// Include the live index and verified local responses, even when a prior
/// question used a different title filter and discarded useful attachments.
async fn material_index(
  root : String,
  day : String,
  q : Request,
  trials : Array[Json],
) -> Array[Material] {
  guard q.issuer.length() == 6 && digits(q.issuer) else {
    fail("Expected a listed issuer for a document search")
  }
  let cache = root + "/disclosures"
  let current = query_index(cache, day, q, trials)
  if current.is_empty() {
    // The verified raw response also contains filings beyond the title
    // requested. Let the reader choose from those records below.
    let year = report_year(q.topic)
    try {
      let (url, hash, batch) = alternate_index(
        cache,
        day,
        q.issuer,
        year + (if year.is_empty() { "" } else { "年" }) + "年度报告",
        false,
      )
      trials.push({
        "url": url,
        "status": "备用接口",
        "digest": hash,
        "rows": batch.length(),
      })
    } catch {
      _ =>
        trials.push({
          "status": "备用接口读取失败",
          "url": "https://np-anotice-stock.eastmoney.com/api/security/ann",
        })
    }
  }
  let rows : Array[Material] = []
  let seen = Set([])
  let add = fn(data : String) {
    let batch = api_rows(data, q.issuer) catch { _ => [] }
    for row in batch {
      if !seen.contains(row.url) {
        seen.insert(row.url)
        rows.push(row)
      }
    }
  }
  for row in current {
    seen.insert(row.url)
    rows.push(row)
  }
  for key in @fs.readdir(cache, sort=true) {
    let path = cache + "/" + key
    if !is_digest(key) ||
      !@fs.exists(path + ".sha256") ||
      @fs.file_size(path) > 2000000L {
      continue
    }
    let data = @fs.read_file(path).text() catch { _ => continue }
    if !data.has_prefix("{") ||
      !data.contains(q.issuer) ||
      digest(data) != @fs.read_file(path + ".sha256").text() {
      continue
    }
    add(data)
  }
  rows.sort_by((a, b) => b.date.compare(a.date))
  rows
}

///|
async fn original_pdf(cache : String, url : String) -> Bytes {
  guard url.has_prefix(disclosure_pdf().prefix + "finalpage/") ||
    url.has_prefix("https://pdf.dfcfw.com/pdf/H2_AN") else {
    fail("Unregistered attachment")
  }
  let path = cache + "/" + digest(url) + ".pdf"
  if @fs.exists(path) && @fs.exists(path + ".sha256") {
    let bytes = @fs.read_file(path).binary()
    guard @crypto.bytes_to_hex_string(@crypto.sha256(bytes)) ==
      @fs.read_file(path + ".sha256").text() else {
      fail("Changed attachment")
    }
    return bytes
  }
  let bytes = public_pdf(url)
  @fs.mkdir(cache, recursive=true, allow_exist=true, permission=0o700)
  @fs.write_file(path, bytes, permission=0o600)
  @fs.write_file(
    path + ".sha256",
    @crypto.bytes_to_hex_string(@crypto.sha256(bytes)),
    permission=0o600,
  )
  bytes
}

///|
async fn scan_page(pdf : Bytes, page : Int32, mode : String) -> String {
  guard page > 0 && mode is ("6" | "11") else {
    fail("Unsupported page or OCR mode")
  }
  let render = @shell.Cmd(
    "pdftoppm",
    [
      "-f",
      page.to_string(),
      "-l",
      page.to_string(),
      "-scale-to",
      "2400",
      "-gray",
      "-singlefile",
      "-png",
      "-",
    ],
    stdin=Binary(pdf),
  ).output(timeout_ms=18000, max_output_bytes=6000000)
  render.check()
  let scan = @shell.Cmd(
    "tesseract",
    ["stdin", "stdout", "-l", "chi_sim+eng", "--psm", mode],
    stdin=Binary(render.stdout_bytes()),
  ).output(timeout_ms=25000, max_output_bytes=140000)
  scan.check()
  scan.stdout()
}

///|
/// Partition within a physical page. Keep line breaks and blank columns for
/// overlay checks. No joins across page, file or machine-readable row IDs.
fn page_windows(
  source : Material,
  raw : String,
  q : Request,
  context~ : Int32 = 2,
) -> Array[Material] {
  let rows = raw
    .split("\n")
    .map(x => x.trim_end().to_owned())
    .filter(x => !x.is_blank())
    .to_array()
  let result = []
  let seen = Set([])
  for i, s in rows {
    if material_rank(s, q) == 0 && !(source.kind == "OCR" && i % 4 == 0) {
      continue
    }
    let a = (i - context).max(0)
    let b = (i + context + 1).min(rows.length())
    let text = rows[a:b].to_owned().join("\n")
    if text.length() > 1200 || seen.contains(text) {
      continue
    }
    seen.insert(text)
    let kind = if source.kind == "PDF" &&
      text.split("\n").any(t => t.trim().contains("   ")) {
      "表格"
    } else {
      source.kind
    }
    result.push(Material::{ ..source, kind, text, })
  }
  result.sort_by((a, b) => material_rank(b.text, q) - material_rank(a.text, q))
  result[:result.length().min(3)].to_owned()
}

///|
async fn pdf_material(
  root : String,
  day : String,
  file : Material,
  q : Request,
  inspect : Bool,
  trials : Array[Json],
  context~ : Int32 = 2,
) -> Array[Material] {
  let bytes = original_pdf(root + "/origins/attachments", file.url)
  let hash = @crypto.bytes_to_hex_string(@crypto.sha256(bytes))
  let read = @shell.Cmd(
    "pdftotext",
    ["-layout", "-enc", "UTF-8", "-", "-"],
    stdin=Binary(bytes),
  ).output(timeout_ms=24000, max_output_bytes=12000000)
  read.check()
  let pages = read.stdout().split("\u{000c}").to_array()
  let candidates : Array[Material] = []
  let blank = []
  for i, p in pages {
    if p.is_blank() {
      if i < pages.length() - 1 {
        blank.push(i + 1)
      }
      continue
    }
    let raw = p.to_owned()
    if material_rank(raw, q) == 0 {
      continue
    }
    candidates.append(
      page_windows(
        { ..file, kind: "PDF", hash, page: i + 1, },
        raw,
        q,
        context~,
      ),
    )
  }
  candidates.sort_by((a, b) => {
    material_rank(b.text, q) - material_rank(a.text, q)
  })
  let result = candidates[:candidates.length().min(8)].to_owned()
  let targets = []
  if inspect && result.get(0) is Some(entry) {
    targets.push(entry.page)
  }
  if !blank.is_empty() {
    targets.append(blank[:blank.length().min(2)].to_owned())
  }
  for page in targets {
    let mut got = false
    for mode in ["6", "11"] {
      let raw = read_index(
        root + "/origins",
        day,
        file.url,
        "scan-" + hash + "-" + page.to_string() + "-" + mode,
        async fn() {
          let s = scan_page(bytes, page, mode)
          guard !s.trim().is_empty() else { fail("Empty OCR") }
          s
        },
      ) catch {
        _ => continue
      }
      let parsed = page_windows(
        { ..file, kind: "OCR", hash, page, },
        raw,
        q,
        context~,
      )
      result.append(parsed)
      if !parsed.is_empty() {
        got = true
        break
      }
    }
    trials.push({
      "url": file.url,
      "page": page,
      "status": if got {
        "OCR 待核"
      } else {
        "OCR 失败"
      },
    })
  }
  result
}
