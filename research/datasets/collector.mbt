///|
/// An inspection cannot introduce a new destination. Start from a public
/// page the search reader actually obtained and verify its original text.
async fn collector_seed(root : String, hash : String) -> (String, String) {
  guard is_digest(hash) && origins(root, hash) is Array(rows) else {
    fail("Missing source receipt")
  }
  for row in rows {
    guard row
      is {
        "kind": "跨站查证",
        "url": String(url),
        "digest": String(d),
        "epoch": String(day),
        ..
      } &&
      hash == d &&
      !host_of(url).is_empty() &&
      !url.to_lower().has_suffix(".pdf") else {
      continue
    }
    let feed = reader(url)
    let raw = feed.capture(
      root + "/origins/pages",
      feed.prefix + day + "/" + digest(url + " document-layout"),
      true,
      _ => fail("Missing source capture"),
    ) catch {
      _ => continue
    }
    if digest(unescape(award_text(raw, spaces=true))) == hash {
      return (url, raw)
    }
  }
  fail("Missing original HTML capture")
}

///|
priv struct ReaderPage {
  url : String
  html : String
  depth : Int32
}

///|
fn reader_sample(
  rows : Array[String],
  terms : Array[String],
  prior : Set[String],
) -> Array[String] {
  let choices = []
  let hints = Set([])
  for term in terms {
    let chars = term.to_lower().iter().to_array()
    for i in 1..<chars.length() {
      if chars[i - 1].to_int() >= 0x4e00 && chars[i].to_int() >= 0x4e00 {
        hints.insert(chars[i - 1].to_string() + chars[i].to_string())
      }
    }
    for token in term.to_lower().split(" ") {
      if token.length() >= 4 {
        hints.insert(token.to_owned())
      }
    }
  }
  for row in rows {
    if row.length() < 10 {
      continue
    }
    let low = row.to_lower()
    let mut score = terms.filter(w => low.contains(w.to_lower())).length() * 20
    for key in hints {
      if low.contains(key) {
        score += 3
      }
    }
    if prior.contains(row) {
      score -= 1000
    }
    choices.push((score + row.length().min(100) / 45, row))
    prior.insert(row)
  }
  choices.sort_by((a, b) => b.0.compare(a.0))
  [
    for (_, line) in choices[:choices.length().min(7)] => redact_numbers(line)
  ]
}

///|
fn sample_page(
  page : ReaderPage,
  links : Array[(String, String)],
  rows : Array[String],
  terms : Array[String],
  prior : Set[String],
) -> Json {
  let urls = []
  // Keep local-language mirrors visible even on a long product menu.
  for (u, label) in links {
    let path = if host_of(u) == host_of(page.url) {
      u[8 + host_of(u).length():].to_owned()
    } else {
      u
    }
    if urls.length() < 55 || host_of(u) != host_of(page.url) {
      urls.push((label + " " + path).trim().to_owned())
    }
  }
  let examples = reader_sample(rows, terms, prior)
  { "page": page.url, "depth": page.depth, "links": urls, "rows": examples }
}

///|
fn next_link(
  r : Rule,
  links : Array[(String, String)],
  visited : Set[String],
) -> String? {
  let mut best = None
  let mut score = 1000
  for (u, label) in links {
    guard !visited.contains(u) &&
      r.rank((label + " " + u).to_lower()) is Some(rank) else {
      continue
    }
    if rank < score {
      best = Some(u)
      score = rank
    }
  }
  best
}

///|
async fn linked_html(cache : String, day : String, url : String) -> String {
  let stop = cache + "/deny-" + day + "-" + host_of(url)
  read_index(cache, day, url, "document-layout", async fn() {
    guard !@fs.exists(stop) else { fail("Host paused") }
    site_read(url, layout=true) catch {
      e => {
        if e.to_string().contains("HTTP 403") ||
          e.to_string().contains("HTTP 429") {
          @fs.write_file(stop, "Host paused", permission=0o600)
        }
        fail(e.to_string())
      }
    }
  })
}

///|
/// A failed selector may still have left the right page in the cache.
/// Surface a few unseen rows to the author, never to the evidence set.
async fn cached_examples(
  cache : String,
  day : String,
  pages : Array[ReaderPage],
  terms : Array[String],
  prior : Set[String],
) -> Array[Json] {
  let seen = Set(pages.map(p => p.url))
  let out : Array[Json] = []
  for page in pages {
    for (url, _) in reader_links(page.url, page.html) {
      if out.length() >= 6 || seen.length() >= 220 {
        return out
      }
      if seen.contains(url) {
        continue
      }
      seen.insert(url)
      let feed = reader(url)
      let key = feed.prefix + day + "/" + digest(url + " document-layout")
      let raw = feed.capture(cache + "/pages", key, true, _ => {
        fail("Cached only")
      }) catch {
        _ => continue
      }
      let rows = reader_rows(
        unescape(award_text(without_comments(raw), spaces=true)),
      ).filter(r => !prior.contains(r))
      let sample = reader_sample(rows, terms, prior)
      if !sample.is_empty() {
        out.push({
          "via": page.url,
          "child": url,
          "rows": sample[:sample.length().min(3)].to_owned(),
        })
      }
    }
  }
  out
}

///|
async fn walk_reader(
  cache : String,
  day : String,
  q : Request,
  seed : ReaderPage,
  rules : Array[Rule],
  wasm? : String,
) -> Json {
  let samples = []
  let trials : Array[Json] = []
  let failures = []
  let docs = []
  let visited = Set([seed.url])
  let prior = Set([])
  let queue = [seed]
  let mut i = 0
  let mut linked = 0
  let mut matches = 0
  while i < queue.length() {
    let page = queue[i]
    i += 1
    let body = unescape(award_text(page.html, spaces=true))
    let rows = reader_rows(
      if page.html.contains("<!--") {
        unescape(award_text(without_comments(page.html), spaces=true))
      } else {
        body
      },
    )
    let links = reader_links(page.url, page.html)
    samples.push(sample_page(page, links, rows, q.terms, prior))
    let picked = if wasm is Some(dir) {
      let ids = select_indices(dir, rows, q.terms, false, page.depth)
      ids[:ids.length().min(6)].map(i => redact_numbers(rows[i]))
    } else {
      extract_rows(rules, rows, q.terms)
    }
    let url = page.url
    let host = host_of(url)
    trials.push({
      "url": url,
      "status": if picked.is_empty() {
        "正文未匹配"
      } else {
        "原文"
      },
      "depth": page.depth,
    })
    if !picked.is_empty() {
      if page.depth > 0 {
        linked += 1
      }
      let title = collapse(unescape(between(page.html, "<title>", "</title>")))
      let doc : Json = {
        "url": url,
        "digest": digest(body),
        "code": "web-" + host,
        "issuer": host,
        "date": "",
        "title": if title.length() is (1..<=160) {
          title
        } else {
          host
        },
        "passages": [{ "page": 1, "text": picked.join(" … ") }],
      }
      docs.push(doc)
      matches += picked.length()
    }
    let next = []
    if wasm is Some(dir) {
      if page.depth < 5 && visited.length() < 10 {
        let anchors = links.map(l => l.1 + " " + l.0)
        for index in select_indices(dir, anchors, q.terms, true, page.depth) {
          let dest = links[index].0
          if !visited.contains(dest) && visited.length() < 10 {
            visited.insert(dest)
            next.push(dest)
          }
        }
      }
    } else {
      for r in rules {
        if visited.length() >= 7 {
          break
        }
        if r.op == "follow" &&
          r.a == page.depth + 1 &&
          next_link(r, links, visited) is Some(dest) {
          visited.insert(dest)
          next.push(dest)
        }
      }
    }
    for dest in next {
      let raw = linked_html(cache, day, dest) catch {
        e => {
          let msg = e.to_string()
          let status = if msg.contains("HTTP 403") {
            "HTTP 403"
          } else if msg.contains("HTTP 429") {
            "HTTP 429"
          } else if msg.contains("Host paused") {
            "暂停访问"
          } else {
            "读取失败"
          }
          failures.push(dest)
          trials.push({ "url": dest, "status": status, "depth": page.depth + 1 })
          continue
        }
      }
      queue.push({ url: dest, html: raw, depth: page.depth + 1, })
    }
  }
  {
    "index": seed.url,
    "index_digest": q.issuer,
    "query": q.subject + " " + q.terms.join(" "),
    "trials": trials,
    "failures": failures,
    "attempts": trials.length(),
    "documents": docs,
    "matches": matches,
    "samples": samples,
    "linked": linked,
    "cached": cached_examples(cache, day, queue, q.terms, prior),
  }
}

///|
async fn load_reader(dir : String, id : String) -> Collector {
  guard is_digest(id) else { fail("Unknown collector revision") }
  let program : Collector = @json.from_json(
    @json.parse(@fs.read_file(dir + "/" + id + ".json").text()),
  )
  guard digest(Json(program).stringify()) == id else {
    fail("Changed collector revision")
  }
  program
}

///|
/// Accepted revisions are immutable. Test failures and seed-only matches
/// return diagnostics, never citations. The previous version stays usable.
async fn collector_packet(
  root : String,
  day : String,
  q : Request,
  input : Json,
) -> Json {
  let (url, html) = collector_seed(root, q.issuer)
  let seed : ReaderPage = { url, html, depth: 0, }
  let dir = root + "/origins/collectors"
  let program : Collector = match input {
    { "program": candidate, .. } => {
      let draft : Collector = @json.from_json(candidate)
      if input is { "parent": String(parent), .. } {
        let old = load_reader(dir, parent)
        reader_tests(compile_reader(draft.code), old.tests)
        let kept = old.tests.copy()
        for t in draft.tests {
          if !kept.any(c => c.html == t.html && c.expect == t.expect) {
            kept.push(t)
          }
        }
        reader_tests(compile_reader(draft.code), draft.tests)
        { ..draft, tests: kept, }
      } else {
        draft
      }
    }
    { "revision": String(id), .. } => {
      guard is_digest(id) else { fail("Unknown collector revision") }
      if @fs.exists(dir + "/" + id + ".json") {
        load_reader(dir, id)
      } else {
        guard input is { "restore": saved, .. } else {
          fail("Collector not installed")
        }
        let original : Collector = @json.from_json(saved)
        guard digest(Json(original).stringify()) == id else {
          fail("Changed collector export")
        }
        original
      }
    }
    _ =>
      return sample_page(
        seed,
        reader_links(url, html),
        reader_rows(unescape(award_text(without_comments(html), spaces=true))),
        q.terms,
        Set([]),
      )
  }
  let rules = compile_reader(program.code)
  reader_tests(rules, program.tests)
  let body = Json(program).stringify()
  let id = digest(body)
  let packet = walk_reader(root + "/origins", day, q, seed, rules)
  guard packet is Object(data) else { fail("No report") }
  let verified = packet is { "linked": Number(n, ..), .. } && n > 0
  if verified {
    @fs.mkdir(dir, recursive=true, allow_exist=true, permission=0o700)
    let path = dir + "/" + id + ".json"
    if !@fs.exists(path) {
      let part = path + "." + digest(input.stringify()) + ".part"
      @fs.write_file(part, body, permission=0o600)
      @fs.rename(part, path, replace=true)
    }
  } else {
    data["documents"] = []
  }
  data["collector"] = {
    "revision": id,
    "passed": program.tests.length(),
    "verified": verified,
    "program": Json(program),
  }
  packet
}

///|
/// List installed collector revisions with their portable source and tests.
/// The result has no network authority. A new run needs an acquired HTML
/// receipt and checks each anchor against the actual publisher page.
/// ```moonbit nocheck
/// let list = @datasets.collectors(root, "factory")
/// ```
pub async fn collectors(root : String, term : String) -> Json {
  let dir = root + "/origins/collectors"
  let rows : Array[Json] = []
  if @fs.exists(dir) {
    for name in @fs.readdir(dir, sort=true) {
      guard name.strip_suffix(".json") is Some(id) && is_digest(id.to_owned()) else {
        continue
      }
      let program = load_reader(dir, id.to_owned())
      if program.code.join(" ").to_lower().contains(term.to_lower()) ||
        id.has_prefix(term) {
        rows.push({ "revision": id.to_owned(), "program": Json(program) })
      }
    }
  }
  list_moonbit(root, term, rows)
  list_moonbit(root, term, rows, family="publishers")
  let methods = root + "/origins/methods"
  if @fs.exists(methods + "/versions") {
    for name in @fs.readdir(methods + "/versions", sort=true) {
      guard name.strip_suffix(".json") is Some(key) && is_digest(key.to_owned()) else {
        continue
      }
      let id = key.to_owned()
      guard method_version(methods, id) is Some(pg) else {
        fail("Changed method revision")
      }
      if id.has_prefix(term) ||
        pg.code.join(" ").to_lower().contains(term.to_lower()) {
        rows.push({
          "kind": "研究方法",
          "language": "MoonBit",
          "revision": id,
          "program": pg,
        })
      }
    }
  }
  let hosts = root + "/origins/hosts"
  if @fs.exists(hosts + "/versions") {
    for name in @fs.readdir(hosts + "/versions", sort=true) {
      guard name.strip_suffix(".json") is Some(k) && is_digest(k.to_owned()) else {
        continue
      }
      let id = k.to_owned()
      let pg = driver_version(hosts, id)
      if id.has_prefix(term) ||
        pg.code.join(" ").to_lower().contains(term.to_lower()) {
        rows.push({
          "kind": "研究宿主",
          "language": "MoonBit",
          "revision": id,
          "program": pg,
        })
      }
    }
  }
  let adapters = root + "/origins/adapters"
  if @fs.exists(adapters) {
    for name in @fs.readdir(adapters, sort=true) {
      guard name.strip_suffix(".json") is Some(id) && is_digest(id.to_owned()) else {
        continue
      }
      let raw = @fs.read_file(adapters + "/" + name).text()
      guard digest(raw) == id.to_owned() else {
        fail("Changed interface revision")
      }
      let program : DataAdapter = @json.from_json(@json.parse(raw))
      if program.code.join(" ").to_lower().contains(term.to_lower()) ||
        id.has_prefix(term) {
        rows.push({
          "kind": "数据接口",
          "language": "MoonBit",
          "revision": id.to_owned(),
          "program": Json(program),
        })
      }
    }
  }
  Json(rows)
}
