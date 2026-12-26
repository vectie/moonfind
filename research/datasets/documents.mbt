///|
/// Prefer the application publication over a later grant mentioned in
/// the same report. Application serial numbers have a different format.
fn patent_number(text : String) -> String? {
  let mut later = None
  let mut first = true
  for tail in text.split("CN") {
    if first {
      first = false
      continue
    }
    guard tail.length() >= 10 && digits(tail[:9].to_owned()) else { continue }
    let id = "CN" + tail[:10].to_owned()
    match tail[9:10] {
      "A" => return Some(id)
      "B" | "U" if later is None => later = Some(id)
      _ => ()
    }
  }
  later
}

///|
async fn patent_pdf(cache : String, epoch : String, id : String) -> String {
  guard patent_number(id) == Some(id) else { fail("Invalid publication") }
  let url = "https://patents.google.com/patent/" + id + "/zh"
  let html = read_index(cache, epoch, url, "html", async fn() {
    let stop = cache + "/patents-hold-" + epoch
    guard !@fs.exists(stop) else { fail("Patent lookup paused") }
    site_read(url) catch {
      _ => {
        @fs.write_file(stop, "Index unavailable\n", permission=0o600)
        fail("Patent lookup unavailable")
      }
    }
  })
  let pdf = between(html, "name=\"citation_pdf_url\" content=\"", "\"")
  guard host_of(pdf) == "patentimages.storage.googleapis.com" &&
    pdf.has_suffix("/" + id + ".pdf") else {
    fail("Missing publication PDF")
  }
  pdf
}

///|
fn page_record(q : Request, co : Company, raw : String, url : String) -> Json? {
  let host = host_of(url)
  let corporate = co.site == host
  let pdf = url.to_lower().has_suffix(".pdf")
  let title = if pdf {
    url.split("/").to_array().last().unwrap().to_owned()
  } else {
    unescape(
      between(raw, "<title", "</title>")
      .split(">")
      .to_array()
      .last()
      .unwrap()
      .trim()
      .to_owned(),
    )
  }
  if q.kind == "产品目录" &&
    ["加入我们", "联系我们", "招聘", "隐私"].any(t => {
      title.contains(t)
    }) {
    return None
  }
  let text = if pdf { raw } else { unescape(award_text(raw)) }
  let subject = q.subject
  let marker = match q.kind {
    "政府公开" => [subject]
    "环评" => ["环境影响", "环评", "环保验收", "建设项目环境"]
    "环保验收" =>
      ["环境保护验收", "环保验收", "环保设施验收"]
    "排污许可" => ["排污许可", "排污登记"]
    "招投标" =>
      [
        "招标", "中标", "采购公告", "采购结果", "成交公告", "投标人",
      ]
    "专利" if pdf => ["申请公布号CN", "授权公告号CN"]
    "专利" =>
      [
        "授权公告号CN", "申请公布号CN", "公开号CN", "公布号为CN",
        "授权公告号为CN", "申请号为CN", "专利申请号为CN", "公开号为CN",
        "专利号为CN", "公告号为CN", "申请号CN", "授权公告号为CN",
        "专利申请号为ZL",
      ]
    "客户认证" =>
      [
        "客户认证", "客户验证", "客户的认证", "客户的验证", "供应商认证",
        "导入验证", "通过验证", "客户认可", "客户导入", "通过认证",
        "通过了认证", "合格供应商", "通过客户", "客户考核", "客户审核",
      ]
    _ =>
      [
        "产品", "平台", "技术参数", "规格", "型号", "工艺", "设备",
        "解决方案", "Product",
      ]
  }
  let compact = text.replace_all(old="\n", new="")
  guard compact.length() > 90 &&
    marker.any(t => compact.contains(t)) &&
    (corporate || compact.contains(subject)) else {
    return None
  }
  if pdf && q.kind == "专利" {
    let number = title.strip_suffix(".pdf").unwrap_or("").to_owned()
    guard number.has_prefix("CN") &&
      compact.contains(number) &&
      compact.contains("国家知识产权局") &&
      (
        compact.contains("申请人" + q.subject) ||
        compact.contains("专利权人" + q.subject)
      ) else {
      return None
    }
  }
  let keys = if corporate {
    if q.kind == "客户认证" {
      marker + q.terms
    } else {
      q.terms + marker
    }
  } else {
    [subject] + q.terms + marker
  }
  let parts = if pdf {
    passages(text, keys)
  } else {
    // Repeated titles and publication metadata can consume the entire short
    // window. Give a project reader room for the body following the heading.
    let project = q.kind
      is ("环评" | "环保验收" | "排污许可" | "政府公开")
    let reach = if project { 1150 } else { 260 }
    let windows : Array[(Int32, String)] = []
    for term in keys {
      let mut start = 0
      for _ in 0..<12 {
        guard compact[start:].find(term) is Some(p) else { break }
        let pos = p + start
        let w = compact[(pos - 90).max(0):(pos + reach).min(compact.length())].to_owned()
        start = pos + term.length()
        if !corporate && !w.contains(subject) {
          continue
        }
        if q.kind
          is ("专利" | "客户认证" | "环保验收" | "排污许可") &&
          !marker.any(t => w.contains(t)) {
          continue
        }
        let mut score = if w.contains(subject) { 3 } else { 0 }
        if q.kind == "专利" && marker.any(m => term == m) {
          score += 8
        }
        for w1 in q.terms {
          if w.contains(w1) {
            score += 4
          }
        }
        if marker.any(t => w.contains(t)) {
          score += 2
        }
        if w.contains("项目") || w.contains("参数") || w.contains("型号") {
          score += 1
        }
        if project && term == subject {
          score += 3
        }
        windows.push((score, w))
      }
    }
    windows.sort_by((a, b) => b.0.compare(a.0))
    guard windows.get(0) is Some((_, w)) else { return None }
    let row : Json = { "page": 1, "text": redact_numbers(w) }
    [row]
  }
  guard !parts.is_empty() else { return None }
  let secondary = host.has_suffix(".sina.com.cn")
  let publisher = if pdf && q.kind == "专利" {
    "专利公开文本"
  } else if corporate {
    subject + " 官网"
  } else if q.kind == "专利" {
    "新浪专利报道（二手）"
  } else if secondary {
    "新浪客户报道（二手）"
  } else {
    host
  }
  let code = if corporate || secondary || q.kind == "专利" {
    q.issuer
  } else {
    "web-" + host
  }
  Some({
    "code": code,
    "issuer": publisher,
    "title": if title.is_empty() {
      publisher + " " + q.kind
    } else {
      title[:title.length().min(150)].to_owned()
    },
    "date": "",
    "url": url,
    "digest": digest(text),
    "passages": parts,
  })
}

///|
/// Avoid treating every university in a headquarters city as an author.
fn affiliation_key(english : String) -> String {
  let stop = [
    "wafer", "level", "chip", "scale", "package", "tianshui", "silicon", "advanced",
    "national", "power", "optical", "electronics", "equipment", "capital", "design",
    "beijing", "shanghai", "hefei", "beijing", "suzhou", "wuhan", "nanjing", "jiangsu",
    "shenzhen", "hangzhou", "xi'an", "xian", "tianjin", "zhejiang", "anhui", "wuxi",
    "shenyang", "guangzhou", "guangdong", "shandong", "ningbo", "xiamen", "chengdu",
    "changzhou", "china", "semiconductor", "technology", "technologies", "electronics",
    "electronic", "co", "ltd", "group", "inc", "corporation", "materials", "microelectronics",
    "integrated", "circuit", "precision", "international",
  ]
  for part in english.split(" ") {
    let t = part.trim().to_owned()
    if t.length() >= 4 &&
      t.iter().all(c => c is ('a'..<='z' | 'A'..<='Z')) &&
      !stop.contains(t.to_lower()) {
      return t
    }
  }
  ""
}

///|
/// Crossref returns fuzzy matches. Require literal author affiliation.
/// A paper is evidence of research, never of supply or mass production.
fn papers(raw : Json, word : String, q : Request) -> Array[Json] {
  guard raw is { "message": { "items": Array(items), .. }, .. } else {
    return []
  }
  let out = []
  for item in items {
    guard item
      is {
        "DOI": String(doi),
        "title": [String(title), ..],
        "author": Array(authors),
        ..
      } &&
      doi.has_prefix("10.") &&
      doi.contains("/") else {
      continue
    }
    let affiliations = []
    for a in authors {
      if a is { "affiliation": Array(entries), .. } {
        for e in entries {
          if e is { "name": String(name), .. } && !affiliations.contains(name) {
            affiliations.push(name)
          }
        }
      }
    }
    let names = affiliations.filter(n => {
      n
      .to_lower()
      .replace_all(old=",", new=" ")
      .replace_all(old="(", new=" ")
      .replace_all(old=")", new=" ")
      .split(" ")
      .any(t => t == word.to_lower())
    })
    guard !names.is_empty() else { continue }
    let year = if item
      is { "published": { "date-parts": [[Number(n, ..), ..], ..], .. }, .. } {
      n.to_int().to_string()
    } else {
      ""
    }
    let body = "作者单位：" + names.join(" / ") + "。" + title
    let mut score = 0
    for term in q.terms + [q.topic] {
      if !term.is_empty() && title.to_lower().contains(term.to_lower()) {
        score += 1
      }
    }
    let doc : Json = {
      "code": q.issuer,
      "issuer": "Crossref 论文元数据",
      "title": title,
      "date": year,
      "url": "https://doi.org/" + doi,
      "digest": digest(doi.to_lower()),
      "passages": [
        { "page": 1, "text": body[:body.length().min(500)].to_owned() },
      ],
    }
    out.push((score, doc))
  }
  out.sort_by((a, b) => b.0.compare(a.0))
  out.map(x => x.1)
}
