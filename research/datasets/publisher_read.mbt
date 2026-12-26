///|
priv struct Publication {
  url : String
  title : String
  hash : String
  format : String
  rows : Array[String]
  links : Array[(String, String)]
}

///|
fn publication(
  url : String,
  raw : String,
  terms : Array[String],
) -> Publication {
  let title = collapse(unescape(between(raw, "<title>", "</title>")))
  let (format, rows, links) = if url.to_lower().has_suffix(".pdf") {
    ("PDF", reader_rows(raw), [])
  } else if (raw.trim().has_prefix("{") || raw.trim().has_prefix("[")) &&
    (@json.parse(raw) catch { _ => Json::null() })
    is (Object(_) | Array(_) as data) {
    let (rows, links) = json_publication(url, data)
    ("JSON", rows, links)
  } else {
    (
      "HTML",
      reader_rows(unescape(award_text(without_comments(raw), spaces=true))),
      advertised_reads(url, raw, terms),
    )
  }
  {
    url,
    hash: digest(raw),
    format,
    rows,
    links,
    title: if title.length() is (2..<=150) {
      title
    } else {
      host_of(url)
    },
  }
}

///|
async fn publisher_fetch(cache : String, day : String, url : String) -> String {
  let stop = cache + "/deny-" + day + "-" + host_of(url)
  let raw = read_index(cache, day, url, "published", async fn() {
    guard !@fs.exists(stop) else { fail("Host paused") }
    site_read(url, layout=true, published=true) catch {
      e => {
        let msg = e.to_string()
        if msg.contains("HTTP 403") || msg.contains("HTTP 429") {
          @fs.write_file(stop, "Host paused", permission=0o600)
        }
        fail(msg)
      }
    }
  })
  if !outbound_citations(url, raw).is_empty() {
    let record : Json = { "url": url, "hash": digest(raw), "epoch": day }
    put_reader(
      cache + "/publishers/references",
      digest(url) + ".json",
      record.stringify(),
    )
  }
  raw
}

///|
fn publication_example(p : Publication, terms : Array[String]) -> Json {
  let links = p.links.map(l => {
    l.1 + " " + l.0[8 + host_of(l.0).length():].to_owned()
  })
  {
    "url": p.url,
    "title": p.title,
    "format": p.format,
    "links": links[:links.length().min(60)].to_owned(),
    "rows": reader_sample(p.rows, terms, Set([])),
  }
}

///|
priv struct Expedition {
  seeds : Array[Publication]
  audit : Array[(String, Array[Json])]
  radius : Int32
  terms : Array[String]
  shown : Map[String, Set[String]]
  seen : Set[String]
  read : async (String) -> String
}

///|
/// Traverse only the requests advertised by this page. Keep the output
/// tied to the complete source, independently of the selected sentence.
async fn Expedition::walk(
  self : Expedition,
  temp : String,
  dir : String,
  traces : Array[Json],
  misses : Array[Json],
) -> Array[Material] {
  let docs = []
  let used = Set([])
  for seed in self.seeds {
    let host = host_of(seed.url)
    let queue = [(seed.url, "", "入口", 0)]
    let queued = Set([seed.url])
    let mut i = 0
    while i < queue.length() {
      let (url, parent, label, depth) = queue[i]
      i += 1
      let p = if depth == 0 {
        seed
      } else {
        let raw = (self.read)(url) catch {
          e => {
            traces.push(publisher_failure(url, parent, e.to_string()))
            continue
          }
        }
        publication(url, raw, self.terms)
      }
      let selected = select_indices(
        temp,
        p.rows,
        self.terms,
        false,
        depth,
        limit=8,
      )
      let sent = self.shown.get(p.hash).unwrap_or(Set([]))
      let picks = if self.audit.any(a => a.0 == url) && self.radius > 0 {
        publication_context(p.rows, selected, self.radius)
      } else {
        selected
      }
      let text = publication_windows(p.rows, picks, sent).join("\n")
      let key = p.hash + ":1"
      let fresh = !text.is_blank() &&
        (!self.seen.contains(key) || !sent.is_empty()) &&
        !used.contains(key)
      if fresh {
        used.insert(key)
        put_reader(dir + "/readings", p.hash, Json(p.rows).stringify())
        docs.push(Material::{
          kind: "发布机构原文",
          url,
          title: p.title,
          issuer: host,
          date: "",
          code: "web-" + host,
          hash: p.hash,
          page: 1,
          text,
        })
      } else if misses.length() < 5 && !p.links.is_empty() {
        misses.push(publication_example(p, self.terms))
      }
      let choices = p.links.map(l => l.1 + " " + l.0)
      let next = if depth < 4 &&
        queue.length() < 10 &&
        !self.audit.any(a => a.0 == seed.url) {
        select_indices(temp, choices, self.terms, true, depth)
      } else {
        []
      }
      let mut count = 0
      for n in next {
        let (dest, caption) = p.links[n]
        if queued.contains(dest) || host_of(dest) != host {
          continue
        }
        queue.push((dest, url, caption, depth + 1))
        queued.insert(dest)
        count += 1
        if queue.length() >= 10 || count >= 5 {
          break
        }
      }
      traces.push({
        "url": url,
        "parent": parent,
        "label": label,
        "format": p.format,
        "title": p.title,
        "digest": p.hash,
        "links": p.links.length(),
        "selected": selected.length(),
        "indices": picks,
        "returned": fresh,
        "interfaces": p.links
        .filter(l => l.1.contains("GET") || l.0.has_suffix(".json"))
        .map(l => l.0),
        "textDigest": if fresh {
          digest(Json(p.rows).stringify())
        } else {
          ""
        },
      })
    }
  }
  docs
}

///|
fn publisher_failure(url : String, parent : String, msg : String) -> Json {
  let reason = if msg.contains("HTTP ") {
    msg[msg.find("HTTP ").unwrap_or(0):].to_owned()
  } else if msg.contains("Host paused") {
    "暂停访问"
  } else if msg.contains("redirect") {
    "跳转至未证实地址"
  } else {
    "未读取"
  }
  {
    "url": url,
    "parent": parent,
    "failure": reason[:reason.length().min(30)].to_owned(),
  }
}

///|
fn publication_history(
  program : Collector,
  action : String,
  reason : String,
) -> Json {
  {
    "language": "MoonBit",
    "revision": digest(Json(program).stringify()),
    "program": program,
    "verified": true,
    "passed": program.tests.length(),
    "action": action,
    "reason": reason,
  }
}

///|
async fn Expedition::develop(
  self : Expedition,
  base : String,
  dir : String,
  q : Request,
  plan : Json,
  feedback : Json,
  traces : Array[Json],
  history : Array[Json],
  author : async (String, String) -> Json,
) -> (Json, Array[Material]) {
  let sample = self.seeds.map(p => publication_example(p, self.terms))
  let task : Json = {
    "review": "复查已下载的页面时，检查旧版是否总选到重复导航，读完全部行再排序。可选相邻行索引（按原序连续入选会连为一句）以保留完整语义。正例 expect 必须直接复制 HTML 的连续可见文字，至少两个字，正例在 terms 为空时必须命中。勿复制旧版漏洞。建议 25 行以内。",
    "topic": q.topic,
    "decision": plan,
    "feedback": feedback,
    "protocol": "按网站样本自主开发数据源。链接还可含公开搜索 GET、JSON GET、附件或 JSON 中的详情路径。JSON 原文按对象分行，键和值成对。链接和正文都要实现，覆盖站内多层路径及不同语言，兼顾客户供应商。优先具体地点、设施和可核实数字。入口最多5个链接。尽量短小。",
  }
  let approved = base + "/reviewed/" + digest(q.subject)
  let pointer = if plan is { "action": "复用", .. } && @fs.exists(approved) {
    approved
  } else {
    base + "/" + digest(q.subject)
  }
  let mut old : Collector? = None
  if @fs.exists(pointer) {
    old = Some(load_reader(base + "/versions", @fs.read_file(pointer).text())) catch {
      _ => None
    }
  }
  let mut last = if old is Some(pg) { Json(pg) } else { Json::null() }
  let mut error = ""
  let mut examples = Json(sample)
  let mut fallback = (Json::null(), [])
  for round in 0..<3 {
    let reuse = round == 0 &&
      old is Some(_) &&
      plan is { "action": "复用", .. }
    let action = if reuse {
      "复用"
    } else if last is Null {
      "编写"
    } else {
      "修订"
    }
    let temp = @fs.tmpdir(prefix="find-publisher")
    defer @fs.rmdir(temp, recursive=true)
    let attempts = []
    let misses = []
    let (pg, docs) = try {
      if !reuse {
        last = author(
          dir + "/source",
          reader_assignment(task, last, error, examples),
        )
      }
      let draft : Collector = @json.from_json(last)
      guard draft.tests.any(t => {
          t.expect.length() >= 2 && t.html.contains(t.expect)
        }) &&
        draft.tests.any(t => t.expect.is_empty()) else {
        fail(
          "tests 正例 expect 必须填写 html 中实际连续出现的至少两个字，如 <p>样例文本</p> 填样例文本，不能写索引、数字0或布尔值。反例 expect 为空字符串。",
        )
      }
      let tests = draft.tests.copy()
      if old is Some(prev) && !reuse {
        for t in prev.tests {
          if !tests.any(r => r.html == t.html && r.expect == t.expect) {
            tests.push(t)
          }
        }
      }
      let pg = Collector::{ code: draft.code, tests, }
      build_reader(temp, pg)
      for (url, samples) in self.audit {
        for p in self.seeds {
          if p.url != url {
            continue
          }
          let ids = select_indices(temp, p.rows, self.terms, false, 0, limit=8)
          let picked = ids.map(n => redact_numbers(p.rows[n]))
          let recovered = samples
            .filter(s => picked.any(t => Json(t) == s))
            .length()
          if recovered < samples.length().min(2) && round < 2 {
            fail(
              "漏读复测只找回 " +
              recovered.to_string() +
              " 条。请调整排序，特别检查重复行号挤占预算，宜分优先级循环输出不同索引，不要原地覆盖索引。前次选中 " +
              Json(picked).stringify() +
              " 复核样本 " +
              Json(samples).stringify(),
            )
          }
        }
      }
      (pg, self.walk(temp, dir, attempts, misses))
    } catch {
      e => {
        error = reader_failure(e.to_string())
        history.push({ "action": action, "error": error, "accepted": false })
        continue
      }
    }
    let reason = if last is { "reason": String(s), .. } { s } else { "" }
    let program = publication_history(pg, action, reason)
    let ok = !docs.is_empty()
    history.push({
      "action": action,
      "accepted": ok,
      "passed": pg.tests.length(),
      "revision": digest(Json(pg).stringify()),
      "pages": docs.length(),
    })
    traces.append(attempts)
    fallback = (program, docs)
    if ok {
      install_reader(base, q.subject, pg)
      break
    }
    examples = Json((sample, misses))
    error = "实跑没有取到未审过的新原文。根据链接、漏读片段和试跑调整路径与选择条件。" +
      Json(attempts).stringify()
  }
  fallback
}
