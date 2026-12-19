///|
/// Public result cards supply destinations, never quotations. Keep the
/// index outside the evidence set even when it highlights a full part number.
fn result_links(html : String, q : Request) -> Array[String] {
  let ranked = []
  for i, block in html.split("class=\"result-content") {
    if i == 0 || i > 24 {
      continue
    }
    let row = block[:block.length().min(6000)].to_owned()
    let href = between(row, "<a href=\"", "\"")
    let text = collapse(unescape(award_text(row, spaces=true))).to_lower()
    if !text.contains(q.subject.to_lower()) || href.is_empty() {
      continue
    }
    let mut score = 0
    for word in q.terms {
      if text.contains(word.to_lower()) {
        score += 1
      }
    }
    if [
        "datasheet", "specification", "产品目录", "产品规格", "选型", "catalog",
        "list table", "display list", "factory", "production line", "生产线",
        "生产基地",
      ].any(w => text.contains(w)) {
      score += 8
    }
    if text.contains(".pdf") {
      score += 1
    }
    if score == 0 {
      continue
    }
    ranked.push((score, href))
  }
  ranked.sort_by((a, b) => b.0.compare(a.0))
  [
    for (_, link) in ranked => link
  ]
}

///|
fn destination(page : String) -> String {
  guard page.split_once("class=\"destination") is Some((_, after)) else {
    return ""
  }
  clean_link(between(after.to_owned(), "href=\"", "\""))
}

///|
async fn search_destination(
  cache : String,
  epoch : String,
  href : String,
) -> String {
  if !href.has_prefix("/go/v1/") {
    return clean_link(href)
  }
  guard href.length() <= 1200 &&
    href[7:]
    .iter()
    .all(c => c is ('a'..<='z' | 'A'..<='Z' | '0'..<='9' | '-' | '_')) else {
    fail("Unknown search link")
  }
  let url = "https://search.brave.com" + href
  let raw = read_index(cache, epoch, url, "destination", async fn() {
    public_read([url])
  })
  destination(raw)
}

///|
fn word_char(c : UInt16) -> Bool {
  (c >= 48 && c <= 57) ||
  (c >= 65 && c <= 90) ||
  (c >= 97 && c <= 122) ||
  c == 45 ||
  c == 95
}

///|
fn occurrence(text : String, term : String) -> Int32? {
  let mut start = 0
  while start < text.length() {
    guard text[start:].find(term) is Some(n) else { break }
    let pos = start + n
    start = pos + term.length()
    if (!word_char(term[0]) || pos == 0 || !word_char(text[pos - 1])) &&
      (
        !word_char(term[term.length() - 1]) ||
        start == text.length() ||
        !word_char(text[start])
      ) {
      return Some(pos)
    }
  }
  None
}

///|
/// Keep enough space for driver names and table cells to remain separate.
fn collapse(text : String) -> String {
  let out = StringBuilder()
  let mut space = false
  for c in text.iter() {
    if c is (' ' | '\t' | '\r' | '\n' | '　' | '\u{a0}') {
      space = true
    } else {
      if space {
        out.write_char(' ')
      }
      space = false
      out.write_char(c)
    }
  }
  out.to_string().trim().to_owned()
}

///|
fn cross_document(
  q : Request,
  url : String,
  raw : String,
  sections~ : Bool = false,
) -> Json? {
  let host = host_of(url)
  let pdf = url.to_lower().has_suffix(".pdf")
  let title = if pdf {
    url.split("/").to_array().last().unwrap().to_owned()
  } else {
    unescape(between(raw, "<title>", "</title>"))
  }
  let body = if pdf { raw } else { unescape(award_text(raw, spaces=true)) }
  let choices = []
  for i, part in body.split("\u{000c}") {
    if !sections && !part.to_owned().to_lower().contains(q.subject.to_lower()) {
      continue
    }
    let text = collapse(part.to_owned())
    if sections {
      let low = text.to_lower()
      let mut score = 0
      let mut pos = -1
      let mut density = 0
      let positions = []
      for k, word in q.terms {
        if low.find(word.to_lower()) is Some(n) && n < text.length() {
          positions.push(n)
          let around = low[(n - 68).max(0):(n + 200).min(low.length())].to_owned()
          let count = q.terms
            .filter(t => around.contains(t.to_lower()))
            .length()
          if count > density {
            pos = n
            density = count
          }
          score += if k == 0 { 4 } else { 2 }
        }
      }
      if pos < 0 || text.contains(".....") {
        continue
      }
      let window = text[(pos - 78).max(0):(pos + 185).min(text.length())].to_owned()
      let mut piece = if pos > 140 {
        text[:70].to_owned() + " … " + window
      } else {
        text[:(pos + 185).min(text.length())].to_owned()
      }
      // A section heading can outrank a label in a distant table note.
      // Preserve those matches on the same page without copying the whole page.
      let mut extra = 0
      for at in positions.rev() {
        if extra == 2 {
          break
        }
        if at >= pos - 78 && at < pos + 175 {
          continue
        }
        let line = text[(at - 26).max(0):(at + 82).min(text.length())].to_owned()
        if !piece.contains(line) {
          piece = piece + " … " + line
          extra += 1
        }
      }
      let row : Json = { "page": i + 1, "text": redact_numbers(piece) }
      choices.push((score, row))
      continue
    }
    let lower = text.to_lower()
    let target = q.subject.to_lower()
    guard occurrence(lower, target) is Some(first) && first < text.length() else {
      continue
    }
    let mut pos = first
    if !pdf {
      let mut start = 0
      let mut best = 0
      for _ in 0..<72 {
        guard occurrence(lower[start:].to_owned(), target) is Some(n) else {
          break
        }
        let at = start + n
        if at >= text.length() {
          break
        }
        let nearby = lower[(at - 135).max(0):(at + 185).min(lower.length())].to_owned()
        let score = q.terms.filter(t => nearby.contains(t.to_lower())).length()
        if score > best {
          pos = at
          best = score
        }
        start = at + target.length()
      }
    }
    // Drawing identifiers and the drive IC can occupy opposite ends of a sheet.
    // Keep the short page heading separate from the match and omit signatures.
    let piece = if pdf && pos > 260 {
      text[:54].to_owned() +
      " … " +
      text[pos - 74:(pos + 89).min(text.length())].to_owned()
    } else {
      text[(pos - 150).max(0):(pos + 193).min(text.length())].to_owned()
    }
    let low = (title + " " + piece).to_lower()
    let score = q.terms
      .filter(t => t != q.subject && low.contains(t.to_lower()))
      .length()
    if score == 0 {
      continue
    }
    let row : Json = { "page": i + 1, "text": redact_numbers(piece) }
    choices.push((score, row))
  }
  if choices.is_empty() {
    return None
  }
  choices.sort_by((a, b) => b.0.compare(a.0))
  Some({
    "url": url,
    "code": "web-" + host,
    "issuer": host,
    "date": "",
    "title": if title.is_blank() {
      host
    } else {
      title[:title.length().min(150)].to_owned()
    },
    "digest": digest(body),
    "passages": [
      for (_, s) in choices[:choices.length().min(2)] => s
    ],
  })
}

///|
async fn cross_reference(
  cache : String,
  dir : String,
  epoch : String,
  q : Request,
  prior : Array[String],
) -> Json {
  let index = "https://search.brave.com/search"
  let exact = "\"" + q.subject + "\""
  let query = exact + (if q.topic.is_blank() { "" } else { " " + q.topic })
  let previous = known(dir)
  let failures = []
  let attempts : Array[Json] = []
  let docs = []
  let reused = []
  let hold = cache + "/brave-hold-" + epoch
  let tried = []
  let links = []
  let proofs = []
  for word in (if query == exact { [query] } else { [query, exact] }) {
    tried.push(word)
    let html = read_index(cache, epoch, index, word, async fn() {
      guard !@fs.exists(hold) else { fail("Index paused") }
      let raw = public_read([index, "-G", "--data-urlencode", "q=" + word]) catch {
        _ => ""
      }
      if !raw.contains("Brave Search") || raw.contains("<title>Captcha") {
        @fs.write_file(hold, "Index unavailable\n", permission=0o600)
        fail("Index unavailable")
      }
      raw
    }) catch {
      _ => {
        failures.push(index)
        ""
      }
    }
    if html.is_empty() {
      break
    }
    proofs.push(digest(html))
    links.append(result_links(html, q))
    if links.length() >= 2 {
      break
    }
  }
  // An earlier search may have reached the correct brand, but a different
  // language or question left useful addresses unvisited. Re-rank locally.
  if links.length() < 2 {
    for phrase in prior {
      if tried.contains(phrase) {
        continue
      }
      let feed = reader(index)
      let key = feed.prefix + epoch + "/" + digest(index + " " + phrase)
      let html = feed.capture(cache + "/pages", key, true, _ => {
        fail("No cached index")
      }) catch {
        _ => continue
      }
      let more = result_links(html, q)
      if !more.is_empty() {
        tried.push("重查 " + phrase)
        proofs.push(digest(html))
        for href in more {
          if !links.contains(href) {
            links.push(href)
          }
        }
      }
      if links.length() >= 6 {
        break
      }
    }
  }
  let visits = Map([])
  let old = [
    for r in previous if r is { "kind": "跨站查证", "url": String(u), .. } =>
      u
  ]
  let mut resolved = 0
  for href in links + old {
    if attempts.length() >= 6 || resolved >= 9 {
      break
    }
    resolved += 1
    let url = search_destination(cache, epoch, href) catch {
      _ => {
        failures.push(index)
        continue
      }
    }
    let host = host_of(url)
    if host.is_empty() ||
      visits.get(host).unwrap_or(0) >= 2 ||
      host == "search.brave.com" ||
      attempts.any(a => a is { "url": String(u), .. } && u == url) {
      continue
    }
    if url.split_once("?") is Some((_, query)) &&
      !query
      .split("&")
      .all(param => {
        param.split_once("=") is Some((key, v)) &&
        key.length() > 0 &&
        key.length() <= 16 &&
        v.length() is (1..<=12) &&
        digits(v.to_owned())
      }) {
      continue
    }
    visits[host] = visits.get(host).unwrap_or(0) + 1
    let stop = cache + "/deny-" + epoch + "-" + host
    let mut status = "原文"
    let raw = read_index(cache, epoch, url, "document-layout", async fn() {
      guard !@fs.exists(stop) else { fail("Host paused") }
      site_read(url, layout=true)
    }) catch {
      e => {
        let error = e.to_string()
        status = if error.contains("Host paused") {
          "暂停访问"
        } else if error.contains("HTTP 403") {
          "HTTP 403"
        } else if error.contains("HTTP 429") {
          "HTTP 429"
        } else if error.contains("HTTP 3") {
          "跳转未读"
        } else {
          "读取失败"
        }
        if status == "HTTP 403" || status == "HTTP 429" {
          @fs.write_file(stop, status, permission=0o600)
        }
        failures.push(url)
        ""
      }
    }
    if !raw.is_empty() {
      if cross_document(q, url, raw) is Some(doc) {
        docs.push(doc)
        if old.contains(url) {
          reused.push(url)
        }
      } else {
        status = "正文未匹配"
      }
    }
    attempts.push({ "url": url, "status": status })
  }
  {
    "index": index,
    "index_digest": digest(proofs.join("")),
    "query": tried.join(" → "),
    "matches": links.length(),
    "attempts": attempts.length(),
    "trials": attempts,
    "failures": failures,
    "documents": docs,
    "reused": reused,
  }
}

///|
/// Resolve an already cited PDF by its receipt, never by a caller-supplied
/// destination. A new question may concern a different page of the same file.
async fn read_sections(cache : String, q : Request) -> Json {
  guard is_digest(q.issuer) && origins(cache, q.issuer) is Array(records) else {
    fail("Expected a recorded PDF digest")
  }
  for row in records {
    guard row
      is {
        "kind": "跨站查证",
        "digest": String(hash),
        "url": String(url),
        "epoch": String(epoch),
        ..
      } &&
      hash == q.issuer &&
      url.to_lower().has_suffix(".pdf") &&
      !host_of(url).is_empty() else {
      continue
    }
    let feed = reader(url)
    let key = feed.prefix + epoch + "/" + digest(url + " document-layout")
    let body = feed.capture(cache + "/origins/pages", key, true, _ => {
      fail("Offline only")
    }) catch {
      _ => continue
    }
    if digest(body) != hash {
      continue
    }
    let doc = if q.kind == "页眉识别" {
      let header = read_index(cache + "/origins", epoch, url, "cover-" + hash, async fn() {
        site_read(url, header_of=hash)
      })
      let cover = collapse(body.split("\u{000c}").to_array()[0].to_owned())
      let line : Json = {
        "page": 1,
        "text": "[页眉 OCR，待复核] " +
        header +
        " … " +
        cover[:cover.length().min(145)].to_owned(),
      }
      let host = host_of(url)
      Some(
        (
          {
            "url": url,
            "title": url.split("/").to_array().last().unwrap().to_owned(),
            "code": "web-" + host,
            "issuer": host,
            "date": "",
            "digest": hash,
            "passages": [line],
          } : Json),
      )
    } else {
      cross_document(q, url, body, sections=true)
    }
    let docs = match doc {
      Some(d) => [d]
      None => []
    }
    return {
      "index": "archive",
      "index_digest": hash,
      "matches": docs.length(),
      "attempts": 1,
      "query": q.subject + " " + q.terms.join(" "),
      "documents": docs,
      "reused": [url],
      "failures": [],
      "trials": [
        {
          "url": url,
          "status": if docs.is_empty() {
            "正文未匹配"
          } else {
            "原文"
          },
        },
      ],
    }
  }
  fail("Original PDF missing")
}

///|
/// Recognize the first-page letterhead, omitting sign-off blocks. Keep OCR
/// separate from the PDF text and return only plausible company lines.
async fn cover_header(bytes : Bytes) -> String {
  let page = @shell.Cmd(
    "pdftoppm",
    ["-scale-to", "2000", "-H", "371", "-singlefile", "-png", "-"],
    stdin=Binary(bytes),
  ).output(timeout_ms=12000, max_output_bytes=3200000)
  page.check()
  let result = @shell.Cmd(
    "tesseract",
    ["stdin", "stdout", "-l", "eng", "--psm", "11"],
    stdin=Binary(page.stdout_bytes()),
  ).output(timeout_ms=12000, max_output_bytes=8192)
  result.check()
  letterhead(result.stdout())
}

///|
fn letterhead(raw : String) -> String raise {
  for line in raw.split("\n") {
    let s = collapse(line.to_owned())
    if s.length() is (7..<=110) &&
      [" inc", "ltd", " co.", " corp", "technology", " gmbh", "limited"].any(w => {
        s.to_lower().contains(w)
      }) {
      return redact_numbers(s)
    }
  }
  fail("No issuer in the cover image")
}
