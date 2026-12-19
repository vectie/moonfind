///|
fn report_year(topic : String) -> String {
  if topic.length() >= 4 {
    for i in 0..<(topic.length() - 3) {
      let s = topic[i:i + 4].to_owned()
      if digits(s) && s.has_prefix("20") {
        return s
      }
    }
  }
  ""
}

///|
fn index_samples(files : Array[Material], q : Request) -> Array[Material] {
  let year = report_year(q.topic)
  let choices = []
  let seen = Set([])
  for f in files {
    let parts = f.title.split("：").to_array()
    let title = parts.last().unwrap().to_owned()
    if seen.contains(title) {
      continue
    }
    seen.insert(title)
    let score = material_rank(title, q) +
      (if !year.is_empty() && f.date.has_prefix(year) { 1 } else { 0 })
    choices.push((score, f))
  }
  choices.sort_by((a, b) => b.0.compare(a.0))
  [
    for (_, m) in choices[:choices.length().min(70)] => m
  ]
}

///|
async fn external_records(
  root : String,
  day : String,
  q : Request,
  trials : Array[Json],
) -> Array[Material] {
  let path = root + "/origins/references.json"
  let result = []
  guard @fs.exists(path) &&
    @json.parse(@fs.read_file(path).text()) is Array(entries) else {
    return []
  }
  for entry in entries {
    guard entry
      is {
        "issuer": String(code),
        "url": String(url),
        "title": String(title),
        ..
      } &&
      code == q.issuer &&
      host_of(url).has_suffix(".gov.cn") &&
      !url.to_lower().has_suffix(".pdf") else {
      continue
    }
    let html = linked_html(root + "/origins", day, url) catch {
      _ => {
        trials.push({ "url": url, "status": "补充来源读取失败" })
        continue
      }
    }
    let host = host_of(url)
    trials.push({ "url": url, "status": "人工补充入口" })
    let rows = reader_rows(
      unescape(award_text(without_comments(html), spaces=true)),
    )
    for row in rows {
      if row.length() >= 16 && material_rank(row, q) > 0 && result.length() < 5 {
        result.push(Material::{
          kind: "网页",
          url,
          title,
          code: "web-" + host,
          issuer: host,
          date: "",
          hash: digest(html),
          page: 1,
          text: redact_numbers(row),
        })
      }
    }
    if result.length() >= 5 {
      break
    }
  }
  result
}

///|
async fn material_research(
  root : String,
  day : String,
  q : Request,
  author : async (String, String) -> Json,
) -> Json {
  let trials = []
  let files = material_index(root, day, q, trials)
  let pool = index_samples(files, q)
  let year = report_year(q.topic)
  let mut seed = files
    .iter()
    .find_first(f => {
      !year.is_empty() &&
      source_fold(f.title).contains(year + "年年度报告")
    })
  if seed is None {
    seed = pool.get(0)
  }
  guard seed is Some(entry) else { fail("No indexed files") }
  let failed = []
  let rows = external_records(root, day, q, trials)
  let pages = pdf_material(root, day, entry, q, true, trials) catch {
    _ => {
      failed.push(entry.url)
      []
    }
  }
  rows.append(pages)
  let baseline = []
  for i, row in rows {
    if row.kind == "PDF" && material_rank(row.text, q) >= 4 {
      baseline.push(i)
    }
  }
  // A previous reader may have downloaded a useful file and then
  // discarded its passages. Sample raw attachments again before review.
  let mut sampled = 0
  for f in pool {
    if sampled >= 2 {
      break
    }
    if f.url == entry.url ||
      !@fs.exists(
        root + "/origins/attachments/" + digest(f.url) + ".pdf.sha256",
      ) {
      continue
    }
    let fresh = pdf_material(root, day, f, q, false, trials) catch {
      _ => continue
    }
    if !fresh.is_empty() {
      rows.append(fresh)
      sampled += 1
      trials.push({
        "url": f.url,
        "status": "复查历史附件",
        "rows": fresh.length(),
      })
    }
  }
  rows.append(pool)
  let job = digest(day + Json(q).stringify())
  let dir = root + "/origins/moonbit/tasks/" + job
  let data = rows.map(m => m.label())
  let result = self_improve(root, dir, q, data, baseline, author)
  finish_material(root, day, q, rows, result, trials, failed, entry)
}

///|
async fn finish_material(
  root : String,
  day : String,
  q : Request,
  rows : Array[Material],
  res : Assessment,
  trials : Array[Json],
  failed : Array[String],
  seed : Material,
) -> Json {
  let selected = res.chosen.map(i => rows[i])
  if res.program is None && res.report is Object(info) {
    info["strategy"] = "literal"
  }
  let docs : Array[Json] = []
  let fetched = Set([seed.url])
  let routes : Array[Json] = []
  if res.program is Some(pg) {
    let temp = @fs.tmpdir(prefix="follow-files")
    defer @fs.rmdir(temp, recursive=true)
    build_reader(temp, pg)
    let expanded = if res.report
      is { "task": { "expand": Array(extra), .. }, .. } {
      q.terms +
      extra.filter_map(t => {
        if t is String(s) && !q.terms.contains(s) {
          Some(s)
        } else {
          None
        }
      })
    } else {
      q.terms
    }
    let follow = { ..q, terms: expanded, }
    let context = if res.report
      is { "task": { "context": Number(n, ..), .. }, .. } {
      n.to_int().max(2).min(6)
    } else {
      2
    }
    if expanded.length() > q.terms.length() || context > 2 {
      let more = pdf_material(root, day, seed, follow, false, trials, context~) catch {
        _ => []
      }
      let (ids, _) = inspect_selector(
        temp,
        more.map(m => m.label()),
        expanded + [q.topic],
      )
      for i in ids {
        if !selected.any(p => {
            p.url == seed.url &&
            p.page == more[i].page &&
            p.text == more[i].text
          }) {
          selected.push(more[i])
        }
      }
      trials.push({
        "url": seed.url,
        "status": "调整范围重读",
        "rows": ids.length(),
      })
    }
    if res.report is { "task": { "query_more": String(query), .. }, .. } &&
      !query.is_blank() &&
      query != q.topic {
      let more = query_index(
        root + "/disclosures",
        day,
        { ..q, topic: query, },
        trials,
      )
      let (picked, _) = inspect_selector(
        temp,
        more.map(m => m.label()),
        q.terms + [query],
      )
      for id in picked.rev() {
        selected.insert(0, more[id])
      }
    }
    if res.report is { "task": { "rescan": true, .. }, .. } &&
      rows.iter().find_first(p => p.kind == "OCR") is Some(prev) {
      let raw = read_index(
        root + "/origins",
        day,
        prev.url,
        "scan-" + prev.hash + "-" + prev.page.to_string() + "-11",
        async fn() {
          scan_page(
            original_pdf(root + "/origins/attachments", prev.url),
            prev.page,
            "11",
          )
        },
      ) catch {
        _ => ""
      }
      let other = page_windows(prev, raw, follow, context~)
      let (picked, _) = inspect_selector(
        temp,
        other.map(m => m.label()),
        q.terms + [q.topic],
      )
      trials.push({
        "url": prev.url,
        "page": prev.page,
        "status": if other.is_empty() {
          "二次识别失败"
        } else {
          "二次识别待核"
        },
      })
      for id in picked {
        selected.push(other[id])
      }
    }
    // A supplemental query can return many editions of one document.
    // Interleave it with the reader's original choices before spending the
    // attachment budget, so it cannot crowd out every original route.
    let first = selected.filter(r => {
      r.kind == "API" && rows.any(p => p.url == r.url)
    })
    let extra = selected.filter(r => {
      r.kind == "API" && !rows.any(p => p.url == r.url)
    })
    let queue = []
    for i in 0..<first.length().max(extra.length()) {
      if first.get(i) is Some(f) {
        queue.push(f)
      }
      if extra.get(i) is Some(f) {
        queue.push(f)
      }
    }
    for file in queue {
      guard file.kind == "API" &&
        fetched.length() < 5 &&
        !fetched.contains(file.url) else {
        continue
      }
      fetched.insert(file.url)
      routes.push({ "digest": file.hash, "title": file.title, "url": file.url })
      let pages = pdf_material(root, day, file, follow, false, trials, context~) catch {
        _ => {
          failed.push(file.url)
          continue
        }
      }
      let (ids, _) = inspect_selector(
        temp,
        pages.map(m => m.label()),
        expanded + [q.topic],
      )
      for i in ids {
        selected.push(pages[i])
      }
      if ids.is_empty() {
        trials.push({ "url": file.url, "status": "正文未匹配" })
      }
    }
  }
  let seen = Set([])
  let checks : Array[Json] = []
  for page in selected {
    if page.kind == "API" {
      continue
    }
    if page.kind == "OCR" {
      checks.push({
        "url": page.url,
        "page": page.page,
        "type": "OCR",
        "excerpt": page.text,
        "status": "待核",
      })
      continue
    }
    let key = page.url + "#" + page.page.to_string()
    if seen.contains(key) {
      continue
    }
    seen.insert(key)
    // Preserve physical line order and boundaries. Distinct source windows
    // cannot be joined into a synthetic sentence or a new table row.
    let lines = []
    for p in selected {
      if p.url == page.url &&
        p.page == page.page &&
        p.kind != "OCR" &&
        !lines.contains(p.text) {
        lines.push(p.text)
      }
    }
    docs.push({
      "url": page.url,
      "code": page.code,
      "issuer": page.issuer,
      "digest": page.hash,
      "title": page.title,
      "date": page.date,
      "passages": [{ "page": page.page, "text": lines.join(" … ") }],
    })
    trials.push({
      "url": page.url,
      "status": "原文",
      "page": page.page,
      "type": page.kind,
    })
  }
  guard res.report is Object(o) else { fail("Missing review") }
  o["index"] = "https://www.cninfo.com.cn/new/fulltextSearch/full"
  o["index_digest"] = Json(seed.hash)
  o["matches"] = Json(docs.length())
  o["attempts"] = Json(trials.length() + failed.length())
  o["query"] = Json(q.subject + " " + q.topic + " " + q.terms.join(" "))
  o["trials"] = Json(trials)
  o["documents"] = Json(docs)
  o["failures"] = Json(failed)
  o["inspection"] = {
    "inputs": rows.length(),
    "routes": routes,
    "scans": checks,
  }
  res.report
}
