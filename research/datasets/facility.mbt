///|
/// For facility questions a name in a financial contract can push every
/// operating report off the short download list. Keep the original URL and
/// date, prefer filings with project or operational detail before downloading.
fn facility_order(
  files : Array[Filing],
  topic : String,
  retry~ : Bool = false,
) -> Array[Filing] {
  // A full-text index can split a name into common words. Use its excerpt
  // for choosing downloads only. The actual PDF must still pass facility_windows.
  fn named(f : Filing) -> Bool {
    f.preview.contains(topic) ||
    f.title.contains(topic) ||
    f.issuer.contains(topic)
  }
  fn rank(f : Filing) -> Int32 {
    let mut score = if f.issuer.length() >= 2 &&
      (topic.contains(f.issuer) || f.issuer.contains(topic)) {
      6
    } else {
      0
    }
    for
      (term, weight) in [
        ("年度报告", 5),
        ("问询", 7),
        ("招股", 7),
        ("募集说明书", 4),
        ("投资者关系", 4),
        ("生产线", 8),
        ("投产", 10),
        ("产能", 7),
        ("项目", 4),
        ("法律意见", -6),
        ("核查意见", -3),
        ("关联交易", -3),
        ("章程", -8),
        ("担保", -5),
        ("审计报告", -4),
      ] {
      if f.title.contains(term) {
        score += weight
      }
    }
    if f.title.contains(topic) {
      score += 3
    }
    if f.preview.contains(topic) {
      score += 24
      for
        term in [
          "晶圆", "产线", "生产线", "厂区", "工厂", "厂房", "英寸",
          "吋", "投产", "量产", "建设地点", "产能", "万片", "制程",
        ] {
        if f.preview.contains(term) {
          score += 3
        }
      }
    }
    score
  }
  let ranked = if retry { files.filter(named) } else { files.copy() }
  ranked.sort_by((a, b) => {
    let delta = rank(b) - rank(a)
    if delta == 0 {
      b.date.compare(a.date)
    } else {
      delta
    }
  })
  ranked
}

///|
/// Look at repeated occurrences, keeping physical page numbers. Only an
/// actual occurrence of the queried name qualifies in a full-text search.
/// Scoring is for retrieval only. A planned project is still worth reading.
fn facility_windows(
  text : String,
  anchor : String,
  terms : Array[String],
) -> Array[Json] {
  let groups : Array[Array[String]] = [
    [
      "厂址", "厂区", "坐落", "生产基地", "项目地址", "建设地点",
      "所在地", "位于", "街道", "开发区", "路", "号楼",
    ],
    [
      "晶圆厂", "生产线", "产线", "英寸", "吋", "晶圆制造", "制造基地",
      "晶圆代工",
    ],
    [
      "片/月", "万片", "月产能", "片/年", "月产", "年产", "设计产能",
      "产能利用率",
    ],
    [
      "纳米", "nm", "微米", "工艺平台", "制程", "工艺节点", "工艺技术",
      "BCD", "CMOS", "MOSFET", "IGBT", "MEMS", "SiC",
    ],
    [
      "投产", "量产", "投运", "已建成", "试产", "试生产", "通线",
      "爬坡", "停产", "达产", "开工", "在建", "搬入", "流片",
    ],
    [
      "供应商", "客户", "采购", "代工", "供货", "配套", "设备", "产销",
    ],
  ]
  let words = if anchor.is_empty() { terms } else { [anchor] }
  let hits : Array[(Int32, Int32, Int32, String)] = []
  for i, page in text.split("\u{000c}").to_array() {
    let body = page.to_owned().replace_all(old="\n", new="")
    let mut best = 0
    let mut category = -1
    let mut fragment = ""
    for word in words {
      let mut start = 0
      for _ in 0..<12 {
        guard start < body.length() && body[start:].find(word) is Some(j) else {
          break
        }
        let pos = start + j
        start = pos + word.length()
        let sample = body[(pos - 164).max(0):(pos + 266).min(body.length())].to_owned()
        let mut score = 0
        let mut group = -1
        let mut strength = 0
        for k, clues in groups {
          let n = clues.filter(t => sample.contains(t)).length()
          if n > 0 {
            score += if k == 5 { 1 } else { 3 + n.min(4) }
            if n > strength {
              strength = n
              group = k
            }
          }
        }
        for t in terms {
          if sample.contains(t) {
            score += 1
          }
        }
        if score > best {
          best = score
          fragment = sample
          category = group
        }
      }
    }
    if best > 0 && category >= 0 {
      hits.push((best, i + 1, category, fragment))
    }
  }
  hits.sort_by((a, b) => {
    if a.0 == b.0 {
      a.1.compare(b.1)
    } else {
      b.0.compare(a.0)
    }
  })
  let rows : Array[Json] = []
  let seen = Set([])
  for diversity in [true, false] {
    for (_, page, group, s) in hits {
      if rows.length() >= 9 {
        break
      }
      if (diversity && seen.contains(group)) ||
        rows.any(row => {
          row is { "page": Number(p, ..), .. } && p.to_int() == page
        }) {
        continue
      }
      seen.insert(group)
      rows.push({ "page": page, "text": s })
    }
  }
  rows
}

///|
/// Address evidence is often in project comparisons far away from the pages
/// that mention output. Give manufacturing context priority over office rows.
fn location_pages(
  pages : Array[String],
  terms : Array[String],
) -> Array[(Int32, Int32, String)] {
  let hits = []
  let places = [
    "实施地点", "项目地址", "项目地点", "建设地点", "厂址", "所在地址",
    "厂区位于", "生产地址", "生产基地", "坐落", "位于", "地块",
    "园区", "工业区", "开发区", "街道", "大道", "路",
  ]
  for i, raw in pages {
    let text = raw.replace_all(old="\n", new="").replace_all(old=" ", new="")
    if !terms.any(t => text.contains(t)) {
      continue
    }
    let mut best = 0
    let mut picked = ""
    for k, word in places {
      let mut start = 0
      for _ in 0..<8 {
        guard start < text.length() && text[start:].find(word) is Some(n) else {
          break
        }
        let pos = start + n
        start = pos + word.length()
        let fragment = text[(pos - 184).max(0):(pos + 244).min(text.length())].to_owned()
        let nearby = text[(pos - 24).max(0):(pos + 80).min(text.length())].to_owned()
        if [
            "注册地址", "联系地址", "办公地址", "通讯地址", "办公地点",
          ].any(t => nearby.contains(t)) {
          continue
        }
        if ![
            "路", "区", "县", "街", "园", "号", "镇", "地块", "大道",
          ].any(t => nearby.contains(t)) {
          continue
        }
        let nterms = terms.filter(t => fragment.contains(t)).length()
        if nterms == 0 {
          continue
        }
        let nsites = [
            "实施地点", "地块", "生产基地", "厂区", "厂房", "晶圆厂",
            "项目建设", "生产线", "产线", "工厂", "项目地点", "建设地点",
          ]
          .filter(t => fragment.contains(t))
          .length()
        if nsites == 0 {
          continue
        }
        let score = nsites * 3 +
          nterms * 2 +
          (if k < 8 { 6 } else { 0 }) +
          (if nearby.contains("号") { 2 } else { 0 })
        if score > best {
          best = score
          picked = fragment
        }
      }
    }
    if best > 0 {
      hits.push((best, i + 1, picked))
    }
  }
  hits.sort_by((a, b) => b.0.compare(a.0))
  hits
}

///|
/// A status qualifier can occur after a capacity figure, or after the
/// second mention of a venture on the same page. Keep the original clause.
fn operating_pages(
  pages : Array[String],
  names : Array[String],
) -> Array[(Int32, Int32, String)] {
  let hits = []
  for page, raw in pages {
    let body = raw.replace_all(old="\n", new="")
    let mut best = 0
    let mut picked = ""
    for name in names {
      let mut from = 0
      for _ in 0..<16 {
        guard from < body.length() && body[from:].find(name) is Some(off) else {
          break
        }
        let pos = from + off
        from = pos + name.length()
        let text = body[(pos - 105).max(0):(from + 335).min(body.length())].to_owned()
        let steps = [
            "通线", "下线", "搬入", "试产", "试生产", "投产", "投片",
            "量产", "产能爬坡", "达产", "停产", "投运", "出货", "已建成",
          ]
          .filter(t => text.contains(t))
          .length()
        if steps == 0 {
          continue
        }
        let detail = [
            "英寸", "吋", "晶圆", "产线", "片/", "生产线", "万片", "产能",
            "验证", "风险量产",
          ]
          .filter(t => text.contains(t))
          .length()
        let score = steps * 3 + detail
        if score > best {
          best = score
          picked = text
        }
      }
    }
    if best > 0 {
      hits.push((best, page + 1, picked))
    }
  }
  hits.sort_by((a, b) => b.0.compare(a.0))
  hits
}

///|
async fn facility_shelf(
  root : String,
  words : Json,
  operations~ : Bool = false,
) -> Json {
  let terms : Array[String] = @json.from_json(words)
  guard terms.length() is (1..<=8) &&
    terms.iter().all(t => t.length() is (2..<=32)) else {
    fail("Invalid facility terms")
  }
  let lib = library(root)
  let ranked : Array[(Int32, Json)] = []
  for v in lib.volumes {
    if v.source.kind != "正文" {
      continue
    }
    let hits = if operations {
      operating_pages(v.pages, terms)
    } else {
      location_pages(v.pages, terms)
    }
    if hits.is_empty() {
      continue
    }
    let s = v.source
    let passages : Array[Json] = hits[:hits.length().min(3)].map(h => {
      ({ "page": h.1, "text": h.2 } : Json)
    })
    ranked.push(
      (
        hits[0].0,
        {
          "issuer": s.issuer,
          "code": s.code,
          "title": s.title,
          "date": s.date,
          "url": s.url,
          "digest": s.hash,
          "passages": passages,
        },
      ),
    )
  }
  ranked.sort_by((a, b) => b.0.compare(a.0))
  let docs = ranked[:ranked.length().min(18)].map(x => x.1)
  {
    "index": "archive",
    "index_digest": lib.fingerprint,
    "query": if operations {
      "生产进度"
    } else {
      "项目地点"
    },
    "matches": ranked.length(),
    "attempts": lib.volumes.length(),
    "failures": [],
    "rejected": lib.rejected,
    "documents": docs,
  }
}
