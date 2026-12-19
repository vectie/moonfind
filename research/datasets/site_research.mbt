///|
/// Follow only previously captured anchors for diagnosis. These samples do
/// not enter the answer unless the compiled selector reaches them itself.
async fn site_examples(
  cache : String,
  day : String,
  seed : ReaderPage,
  terms : Array[String],
) -> Array[Json] {
  let queue = [seed]
  let seen = Set([seed.url])
  let prior = Set([])
  let examples = []
  let mut i = 0
  while i < queue.length() {
    let page = queue[i]
    i += 1
    for (url, label) in reader_links(page.url, page.html) {
      if queue.length() >= 21 || seen.length() > 600 {
        return examples
      }
      if seen.contains(url) || page.depth >= 5 {
        continue
      }
      seen.insert(url)
      let feed = reader(url)
      let raw = feed.capture(
        cache + "/pages",
        feed.prefix + day + "/" + digest(url + " document-layout"),
        true,
        _ => fail("cache only"),
      ) catch {
        _ => continue
      }
      let rows = reader_rows(
        unescape(award_text(without_comments(raw), spaces=true)),
      ).filter(r => !prior.contains(r))
      let sample = reader_sample(rows, terms, prior)
      let depth = page.depth + 1
      examples.push({
        "via": page.url,
        "label": label,
        "child": url,
        "depth": depth,
        "rows": sample[:sample.length().min(2)].to_owned(),
      })
      queue.push({ url, html: raw, depth, })
    }
  }
  examples
}

///|
fn diagnostic_sample(packet : Json) -> Json {
  guard packet is Object(o) else { return packet }
  let projection = o.copy()
  projection.remove("collector")
  projection.remove("cached")
  if packet is { "samples": Array(pages), .. } {
    let seen = Set([])
    let examples : Array[Json] = []
    for page in pages {
      if page
        is {
          "page": url,
          "depth": depth,
          "rows": rows,
          "links": Array(links),
          ..
        } {
        let extra = links.filter(link => {
          let key = link.stringify()
          if seen.contains(key) {
            return false
          }
          seen.insert(key)
          true
        })
        examples.push({
          "page": url,
          "depth": depth,
          "rows": rows,
          "links": extra,
        })
      }
    }
    projection["samples"] = Json(examples)
  }
  Json::object(projection)
}

///|
async fn site_seed(root : String, q : Request) -> (Request, ReaderPage) {
  let mut id = q.issuer
  if id.is_empty() && origins(root, q.subject) is Array(rows) {
    let mut latest = ""
    for entry in rows {
      if entry
        is {
          "kind": "跨站查证",
          "subject": String(s),
          "digest": String(hash),
          "epoch": String(day),
          "url": String(url),
          ..
        } &&
        s == q.subject &&
        !url.to_lower().has_suffix(".pdf") &&
        day > latest {
        latest = day
        id = hash
      }
    }
  }
  let (url, html) = collector_seed(root, id)
  ({ ..q, issuer: id, }, { url, html, depth: 0, })
}

///|
async fn list_moonbit(root : String, term : String, rows : Array[Json]) -> Unit {
  let dir = root + "/origins/moonbit/versions"
  if !@fs.exists(dir) {
    return
  }
  for name in @fs.readdir(dir, sort=true) {
    guard name.strip_suffix(".json") is Some(id) && is_digest(id.to_owned()) else {
      continue
    }
    let program = load_reader(dir, id.to_owned())
    if id.has_prefix(term) ||
      program.code.join(" ").to_lower().contains(term.to_lower()) ||
      "moonbit".contains(term.to_lower()) {
      rows.push({
        "revision": id.to_owned(),
        "language": "MoonBit",
        "program": Json(program),
      })
    }
  }
}

///|
fn site_coverage(
  packet : Json,
  seed : ReaderPage,
  terms : Array[String],
) -> (Int32, Int32) {
  let hits = Set([])
  let pages = Set([])
  if packet is { "documents": Array(docs), .. } {
    for doc in docs {
      guard doc
        is {
          "url": String(url),
          "digest": String(hash),
          "passages": [{ "text": String(body), .. }],
          ..
        } &&
        url != seed.url else {
        continue
      }
      for t in terms {
        if body.to_lower().contains(t.to_lower()) {
          hits.insert(t)
          pages.insert(hash)
        }
      }
    }
  }
  (hits.length(), pages.length())
}

///|
fn with_regressions(
  draft : Collector,
  previous : Collector?,
) -> Collector raise {
  ignore(reader_suite(draft.tests))
  let tests = draft.tests.copy()
  if previous is Some(pg) {
    for t in pg.tests {
      if !tests.any(old => old.html == t.html && old.expect == t.expect) {
        tests.push(t)
      }
    }
  }
  { ..draft, tests, }
}

///|
async fn evaluate_reader(
  cache : String,
  day : String,
  q : Request,
  seed : ReaderPage,
  program : Collector,
) -> Json {
  let tmp = @fs.tmpdir(prefix="moonfind-selector")
  defer @fs.rmdir(tmp, recursive=true)
  build_reader(tmp, program)
  walk_reader(cache, day, q, seed, [], wasm=tmp)
}

///|
async fn install_reader(
  base : String,
  host : String,
  program : Collector,
) -> Unit {
  let body = Json(program).stringify()
  let id = digest(body)
  put_reader(base + "/versions", id + ".json", body)
  write_reader_module(base + "/versions/" + id, program)
  let name = digest(host)
  put_reader(base, name + "." + id + ".part", id)
  @fs.rename(
    base + "/" + name + "." + id + ".part",
    base + "/" + name,
    replace=true,
  )
}

///|
fn overlooked_pages(
  packet : Json,
  prior : Array[Json],
  terms : Array[String],
) -> Array[String] {
  let gaps = []
  let mut text = ""
  if packet is { "documents": Array(docs), .. } {
    for doc in docs {
      if doc is { "passages": [{ "text": String(s), .. }], .. } {
        text += s.to_lower() + "\n"
      }
    }
  }
  for t in terms {
    let word = t.to_lower()
    if text.contains(word) {
      continue
    }
    for page in prior {
      if page is { "child": String(url), "rows": Array(rows), .. } &&
        rows.any(r => r is String(line) && line.to_lower().contains(word)) {
        gaps.push(t + " " + url)
        if gaps.length() >= 10 {
          return gaps
        }
      }
    }
  }
  gaps
}

///|
async fn research_site(
  root : String,
  day : String,
  request : Request,
  author : async (String, String) -> Json,
) -> Json {
  let (q, seed) = site_seed(root, request)
  let host = host_of(seed.url)
  let cache = root + "/origins"
  let base = cache + "/moonbit"
  let job = digest(day + Json(q).stringify())
  let dir = base + "/tasks/" + job
  let pointer = base + "/" + digest(host)
  let history : Array[Json] = []
  let mut current : Collector? = None
  let mut last = Json::null()
  let mut best = 0
  let mut selected : Json? = None
  let mut error = ""
  let mut sample = Json::null()
  let mut task = Json::null()
  let mut prior : Array[Json] = []
  for attempt in 0..<4 {
    let reuse = attempt == 0
    let action = if reuse {
      "复用"
    } else if attempt == 1 && current is None {
      "编写"
    } else {
      "修订"
    }
    let mut reason = "重跑站点采集器和全部测试"
    let candidate : Collector = try {
      if reuse {
        if !@fs.exists(pointer) {
          // A plain link and literal match need no model or compiler.
          let clauses = q.terms.map(t => [t.to_lower()])
          let rules : Array[Rule] = [
            { op: "follow", a: 1, b: 0, clauses, },
            { op: "emit", a: 0, b: 0, clauses, },
          ]
          sample = walk_reader(cache, day, q, seed, rules)
          let (covered, linked) = site_coverage(sample, seed, q.terms)
          if covered == q.terms.length() && linked > 0 && sample is Object(o) {
            o["strategy"] = "literal"
            selected = Some(sample)
            break
          }
          if reader_links(seed.url, seed.html).is_empty() {
            error = "入口未提供可跟进的站内链接"
            break
          }
          error = "入口的直接链接和字面查找只覆盖\{covered}/\{q.terms.length()}个词，暂无可复用的站内程序"
          continue
        }
        let pg = load_reader(base + "/versions", @fs.read_file(pointer).text())
        current = Some(pg)
        last = Json(pg)
        pg
      } else {
        if attempt == 1 {
          if sample is Null {
            sample = walk_reader(cache, day, q, seed, [])
          }
          if prior.is_empty() {
            prior = site_examples(cache, day, seed, q.terms)
          }
          task = {
            "owner": "MoonFind",
            "id": job,
            "host": host,
            "query": Json(q),
            "gap": error,
            "prior": prior,
          }
          put_reader(dir, "task.json", task.stringify())
        }
        let draft = author(
          dir + "/try-" + attempt.to_string(),
          reader_assignment(task, last, error, diagnostic_sample(sample)),
        )
        last = draft
        guard draft is { "reason": String(why), .. } &&
          why.length() <= 350 &&
          draft.stringify().length() <= 24000 else {
          fail("需要完整程序、诊断与测试")
        }
        reason = why
        with_regressions(@json.from_json(draft), current)
      }
    } catch {
      e => {
        error = e.to_string()
        history.push({ "action": action, "reason": reason, "error": error })
        continue
      }
    }
    let id = digest(Json(candidate).stringify())
    let packet = evaluate_reader(cache, day, q, seed, candidate) catch {
      e => {
        error = e.to_string()
        history.push({
          "action": action,
          "reason": reason,
          "revision": id,
          "error": error,
        })
        continue
      }
    }
    sample = packet
    let (covered, linked) = site_coverage(packet, seed, q.terms)
    let score = covered * 10 + linked
    let passed = candidate.tests.length()
    history.push({
      "action": action,
      "reason": reason,
      "revision": id,
      "passed": passed,
      "linked": linked,
      "verified": linked > 0,
      "gain": score,
    })
    if score > best && packet is Object(o) {
      o["collector"] = {
        "language": "MoonBit",
        "revision": id,
        "verified": true,
        "passed": passed,
        "program": Json(candidate),
      }
      best = score
      selected = Some(packet)
      current = Some(candidate)
      if !reuse {
        install_reader(base, host, candidate)
      }
    }
    if covered == q.terms.length() && linked > 0 {
      break
    }
    if prior.is_empty() {
      prior = site_examples(cache, day, seed, q.terms)
    }
    let missed = overlooked_pages(packet, prior, q.terms)
    if missed.is_empty() && linked > 0 {
      break
    }
    error = "实际试跑有\{linked}个子页命中问题词，覆盖\{covered}/\{q.terms.length()}。样本中已有证据但未提取的词和所在页 " +
      Json(missed).stringify() +
      "。请按 prior 逐级核查从入口绕到遗漏文章的必要跳转和实际锚文本，避免因中间页标题或大小写漏链。保留已有命中并拓展覆盖。"
  }
  if sample is Null {
    sample = walk_reader(cache, day, q, seed, [])
  }
  let answer = selected.unwrap_or(sample)
  guard answer is Object(o) else { fail("Missing site report") }
  if selected is None {
    o["documents"] = []
    o["error"] = Json(error)
  }
  o.remove("samples")
  o.remove("cached")
  o["history"] = Json(history)
  if task is Object(t) {
    t.remove("prior")
    o["task"] = task
    put_reader(dir, "outcome.json", answer.stringify())
  }
  answer
}
