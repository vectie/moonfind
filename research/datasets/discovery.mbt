///|
/// Keep per-query packets for exact offline replay. Share index and page
/// captures independently so a new question can ask different things of
/// an already-read document without another network request.
fn reader(base : String) -> Feed {
  {
    name: "origins",
    revision: "v1",
    kind: "public",
    prefix: "https://" + host_of(base) + "/",
  }
}

///|
async fn read_index(
  cache : String,
  epoch : String,
  base : String,
  key : String,
  read : async () -> String,
) -> String {
  let feed = reader(base)
  shared_capture(
    feed,
    cache + "/pages",
    feed.prefix + epoch + "/" + digest(base + " " + key),
    false,
    async fn(_) { read() },
  )
}

///|
fn book_key(q : Request) -> String {
  digest(q.issuer + " " + q.subject)
}

///|
async fn known(dir : String) -> Array[Json] {
  let rows = []
  if @fs.exists(dir) {
    for f in @fs.readdir(dir, sort=true) {
      if f.has_suffix(".json") {
        let row = @json.parse(@fs.read_file(dir + "/" + f).text())
        rows.push(row)
      }
    }
  }
  rows
}

///|
/// Search successful public reads by organization, material type, title
/// or origin. No network access.
/// ```moonbit nocheck
/// let records = @datasets.origins(root, "环评")
/// ```
pub async fn origins(root : String, term : String) -> Json {
  let dir = root + "/origins/sources"
  let out = []
  let shared = root + "/origins/catalog.json"
  if @fs.exists(shared) &&
    @json.parse(@fs.read_file(shared).text()) is Array(rows) {
    for r in rows {
      if r.stringify().contains(term) {
        out.push(r)
      }
    }
  }
  if @fs.exists(dir) {
    for key in @fs.readdir(dir, sort=true) {
      if is_digest(key) {
        for row in known(dir + "/" + key) {
          if row.stringify().contains(term) && !out.contains(row) {
            out.push(row)
          }
        }
      }
    }
  }
  Json(out)
}

///|
async fn remember(
  dir : String,
  q : Request,
  epoch : String,
  doc : Json,
) -> Unit {
  guard doc
    is {
      "url": String(url),
      "title": String(title),
      "digest": String(hash),
      ..
    } else {
    fail("Missing record")
  }
  let row : Json = {
    "kind": q.kind,
    "subject": q.subject,
    "issuer": q.issuer,
    "host": host_of(url),
    "url": url,
    "title": title,
    "digest": hash,
    "epoch": epoch,
  }
  @fs.mkdir(dir, recursive=true, allow_exist=true, permission=0o700)
  let file = dir + "/" + digest(q.kind + url) + ".json"
  let part = file + "." + digest(Json(q).stringify()) + ".part"
  @fs.write_file(part, row.stringify(), permission=0o600)
  @fs.rename(part, file, replace=true)
}

///|
fn check_request(q : Request) -> Unit raise {
  guard q.kind
    is ("项目查证"
    | "站内查证"
    | "自编采集"
    | "页眉识别"
    | "原件追读"
    | "跨站查证"
    | "政府公开"
    | "环评"
    | "环保验收"
    | "排污许可"
    | "招投标"
    | "产品目录"
    | "客户认证"
    | "专利"
    | "论文") &&
    q.subject.length() is (2..<=48) &&
    q.issuer.length() <= 64 &&
    q.topic.length() <= 64 &&
    q.terms.length() is (1..<=8) &&
    q.terms.iter().all(t => t.length() is (2..<=32)) &&
    !(q.subject + q.topic)
    .iter()
    .any(c => c is (':' | '/' | '\n' | '\r' | '\\' | '@')) else {
    fail("Expected a topic and public organization, not a URL")
  }
}

///|
/// Discover sources from a subject and research question. The request
/// carries no executable readers or endpoints.
/// ```moonbit nocheck
/// let rows = @datasets.discover(
///   root,
///   day,
///   {
///     "issuer": "688249",
///     "subject": "晶合集成",
///     "topic": "设备",
///     "terms": ["设备"],
///     "kind": "招投标",
///   },
///   true,
/// )
/// ```
pub async fn discover(
  root : String,
  epoch : String,
  query : Json,
  offline : Bool,
) -> Json {
  guard valid_date(epoch) else { fail("Invalid cache date") }
  if query is { "kind": "批量回评", .. } {
    return collection_outcome(root, query, offline)
  }
  if query is { "kind": "自主研读", "subject": String(model), .. } {
    let goal = if query is { "goal": String(s), .. } { s } else { "" }
    return study(root, epoch, model, goal, offline, claw_author)
  }
  if query is { "kind": "存量复查", "subject": String(model), .. } {
    return archive_review(root, epoch, model, offline, claw_author)
  }
  let q : Request = @json.from_json(query)
  if q.kind == "批量查证" {
    return collection_review(root, epoch, q, query, offline, claw_author)
  }
  check_request(q)
  let cache = root + "/origins"
  let feed : Feed = {
    name: "packets",
    kind: "index",
    revision: "v1",
    prefix: "https://www.so.com/",
  }
  let previous = match query {
    { "prior": Array(words), .. } if q.kind == "跨站查证" =>
      [
        for item in words[:words.length().min(5)] if item is String(s) &&
        s.length() <= 104 => s
      ]
    _ => []
  }
  let prefix = feed.prefix + epoch + "/v2/"
  let key = if q.kind == "自编采集" {
    // Earlier live trials have a different sampling algorithm. Only offline
    // replay can select an old packet. Never use it for a new evaluation.
    let input = query.stringify()
    let mut key = prefix + digest("reader3:" + input)
    if offline && !@fs.exists(cache + "/packets/" + digest(key) + ".sha256") {
      for legacy in ["reader2:", ""] {
        let older = prefix + digest(legacy + input)
        if @fs.exists(cache + "/packets/" + digest(older) + ".sha256") {
          key = older
          break
        }
      }
    }
    key
  } else {
    prefix + digest(Json(q).stringify() + previous.join("\n"))
  }
  let dir = cache + "/sources/" + book_key(q)
  // Keep failed development diagnostics in the task directory. A missing
  // runtime or a failed draft must not freeze a failure as today's result.
  let mut pending : Json? = None
  let raw = shared_capture(feed, cache + "/packets", key, offline, async fn(_) {
    let result = if q.kind == "项目查证" {
      material_research(root, epoch, q, claw_author)
    } else if q.kind == "站内查证" {
      research_site(root, epoch, q, claw_author)
    } else if q.kind == "自编采集" {
      collector_packet(root, epoch, q, query)
    } else if q.kind is ("原件追读" | "页眉识别") {
      read_sections(root, q)
    } else if q.kind == "跨站查证" {
      cross_reference(cache, dir, epoch, q, previous)
    } else {
      explore_documents(cache, dir, epoch, q)
    }
    if (
        q.kind is ("项目查证" | "站内查证") &&
        result is { "documents": [], .. }
      ) ||
      (q.kind == "项目查证" && result is { "error": _, .. }) {
      pending = Some(result)
      fail("No verified site answer")
    }
    result.stringify()
  }) catch {
    _ if pending is Some(miss) => return miss
    e => raise e
  }
  let result = @json.parse(raw)
  if !offline &&
    q.kind != "原件追读" &&
    q.kind != "页眉识别" &&
    result is { "documents": Array(docs), .. } {
    for doc in docs {
      remember(dir, q, epoch, doc)
    }
  }
  result
}

///|
async fn explore_documents(
  cache : String,
  dir : String,
  epoch : String,
  q : Request,
) -> Json {
  let failures = []
  let co = if q.kind is ("产品目录" | "客户认证" | "论文") {
    company(cache, epoch, q) catch {
      _ => {
        failures.push("datacenter-web.eastmoney.com")
        Company::{ site: "", english: "", }
      }
    }
  } else {
    Company::{ site: "", english: "", }
  }
  let previous = known(dir)
  let shared = cache + "/catalog.json"
  if @fs.exists(shared) &&
    @json.parse(@fs.read_file(shared).text()) is Array(links) {
    for link in links {
      if link is { "subject": String(s), "issuer": String(id), .. } &&
        s == q.subject &&
        id == q.issuer {
        previous.push(link)
      }
    }
  }
  let old = Map([])
  for r in previous {
    if r is { "url": String(u), "digest": String(hash), "kind": String(k), .. } &&
      k == q.kind &&
      allowed(q.kind, co, u) {
      old[u] = hash
    }
  }
  let hits = []
  let reused = []
  let candidates = []
  let mut attempts = 0
  let mut index = "https://www.so.com/s"
  let mut proof = ""
  let mut query = q.topic
  if q.kind == "论文" {
    index = "https://api.crossref.org/works"
    let word = affiliation_key(co.english)
    if word.length() >= 3 {
      query = word
      let raw = read_index(cache, epoch, index, word, async fn() {
        public_read([
          index,
          "-G",
          "--data-urlencode",
          "query.affiliation=" + word,
          "-d",
          "rows=16&select=title,DOI,author,abstract,published",
        ])
      })
      proof = digest(raw)
      let articles = papers(@json.parse(raw), word, q)
      attempts = 1
      for doc in articles {
        if doc is { "url": String(u), .. } {
          candidates.push(u)
          if hits.length() < 3 {
            hits.push(doc)
            if previous.any(r => r is { "url": String(v), .. } && u == v) {
              reused.push(u)
            }
          }
        }
      }
    }
  } else {
    if !co.site.is_empty() {
      index = "https://" + co.site + "/"
      let raw = read_index(cache, epoch, index, "html", async fn() {
        site_read(index)
      }) catch {
        _ => {
          failures.push(index)
          ""
        }
      }
      if !raw.is_empty() {
        proof = digest(raw)
        candidates.append(links(raw, q, co, false))
        candidates.push(index)
      }
    }
    let mut direct = false
    if q.kind is ("招投标" | "专利" | "客户认证") {
      try directory(cache, epoch, co, q) catch {
        _ => failures.push("directory")
      } noraise {
        (api, hash, word, items) => {
          index = api
          proof = hash
          query = word
          direct = !items.is_empty()
          if items.get(0) is Some(first) {
            candidates.insert(0, first)
          }
          candidates.append(items)
        }
      }
    }
    if !direct &&
      (
        q.kind != "产品目录" ||
        (!co.site.is_empty() && candidates.is_empty())
      ) {
      index = "https://www.so.com/s"
      let scope = match q.kind {
        "专利" => "finance.sina.com.cn"
        "产品目录" => co.site
        _ => "gov.cn"
      }
      let topic = match q.kind {
        "环评" => "环境影响"
        "环保验收" => "竣工环境保护验收"
        "排污许可" => "排污许可证"
        "招投标" => "招标"
        "客户认证" => "客户验证"
        "专利" => "专利"
        _ => "产品"
      }
      query = "site:" + scope + " " + q.subject + " " + topic + " " + q.topic
      if q.kind == "政府公开" {
        query = "site:gov.cn " + q.subject + " " + q.topic
      }
      for trial in 0..<2 {
        if trial == 1 {
          if q.topic.is_blank() || q.kind is ("产品目录" | "政府公开") {
            break
          }
          query = "site:" + scope + " " + q.subject + " " + topic
        }
        let raw = read_index(cache, epoch, index, query, async fn() {
          search_page(cache, epoch, index, query)
        }) catch {
          _ => {
            failures.push(index)
            ""
          }
        }
        if !raw.is_empty() {
          proof = digest(raw)
          let results = links(raw, q, co, true)
          if q.kind == "客户认证" && results.get(0) is Some(r) {
            candidates.insert(0, r)
          }
          candidates.append(results)
          if !results.is_empty() {
            break
          }
        } else {
          break
        }
      }
      if candidates.is_empty() && q.kind == "政府公开" {
        let alternatives = []
        let attempts = []
        public_indexes(
          cache.strip_suffix("/origins").unwrap().to_owned(),
          epoch,
          [query],
          alternatives,
          attempts,
        )
        for c in alternatives {
          if allowed(q.kind, co, c.url) {
            candidates.push(c.url)
            index = c.via
          }
        }
        proof = digest(Json(attempts).stringify())
      }
    }
    let seen = Set([])
    let queue = old.keys().to_array()
    queue.sort_by((a, b) => {
      if a.has_suffix(".pdf") == b.has_suffix(".pdf") {
        a.compare(b)
      } else if a.has_suffix(".pdf") {
        -1
      } else {
        1
      }
    })
    // Leave room for new publishers, even if old material still matches.
    let order = queue[:queue.length().min(1)].to_owned() + candidates + queue
    let mut resolved = false
    if q.kind == "专利" &&
      patent_number(q.topic + " " + q.terms.join(" ")) is Some(id) {
      resolved = true
      if queue.iter().find_first(u => u.has_suffix("/" + id + ".pdf"))
        is Some(known_pdf) {
        order.insert(0, known_pdf)
      } else {
        try patent_pdf(cache, epoch, id) catch {
          _ => failures.push("patents.google.com/" + id)
        } noraise {
          pdf => order.insert(0, pdf)
        }
      }
    }
    let mut i = 0
    while i < order.length() && attempts < 5 && hits.length() < 3 {
      let u = order[i]
      i += 1
      guard allowed(q.kind, co, u) && !seen.contains(u) else { continue }
      seen.insert(u)
      attempts += 1
      let raw = read_index(cache, epoch, u, "html", async fn() { site_read(u) }) catch {
        _ => {
          failures.push(u)
          continue
        }
      }
      if page_record(q, co, raw, u) is Some(doc) {
        // Resolve a number from a matching report once per search.
        // The PDF goes through the same applicant and page checks as
        // a previously catalogued document.
        if q.kind == "专利" &&
          !resolved &&
          !u.has_suffix(".pdf") &&
          doc is { "passages": [{ "text": String(body), .. }], .. } &&
          patent_number(body) is Some(id) &&
          !order.any(link => link.has_suffix("/" + id + ".pdf")) {
          resolved = true
          try patent_pdf(cache, epoch, id) catch {
            _ => failures.push("patents.google.com/" + id)
          } noraise {
            pdf => order.insert(i, pdf)
          }
        }
        if q.kind is ("环评" | "环保验收" | "排污许可" | "招投标") &&
          !u.to_lower().has_suffix(".pdf") {
          for pdf in supplements(raw, u, subject=q.subject).rev() {
            if !order.contains(pdf) {
              order.insert(i, pdf)
            }
          }
        }
        if old.contains(u) {
          reused.push(u)
        }
        hits.push(doc)
      }
    }
    candidates.clear()
    candidates.append(
      Set(order.filter(u => allowed(q.kind, co, u))).iter().to_array(),
    )
  }
  {
    "index": index,
    "index_digest": proof,
    "query": query,
    "epoch": epoch,
    "kind": q.kind,
    "matches": candidates.length(),
    "attempts": attempts,
    "failures": failures,
    "documents": hits,
    "reused": reused,
  }
}
