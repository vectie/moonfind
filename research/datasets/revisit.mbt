///|
async fn cited_text(
  root : String,
  url : String,
  expected : String,
  offline : Bool,
) -> String {
  guard is_digest(expected) &&
    (
      url.has_prefix("https://static.cninfo.com.cn/finalpage/") ||
      url.has_prefix("https://pdf.dfcfw.com/pdf/")
    ) else {
    fail("Expected a filing citation")
  }
  let feed : Feed = if url.has_prefix("https://pdf.dfcfw.com/") {
    {
      name: "eastmoney",
      revision: "v1",
      kind: "filing",
      prefix: "https://pdf.dfcfw.com/pdf/",
    }
  } else {
    disclosure_pdf()
  }
  let body = feed.capture(root + "/disclosures", url, offline, url => {
    let text = filing_text(url)
    guard digest(text) == expected else {
      fail("Downloaded text differs from the cited revision")
    }
    text
  })
  guard digest(body) == expected else { fail("Citation digest mismatch") }
  body
}

///|
/// Reopen a cited text revision, preserving physical page order including
/// empty interior pages. Pass offline=true for a strictly local read.
/// ```moonbit nocheck
/// let pages = @datasets.filing_pages(root, citation.url, citation.digest, true)
/// ```
pub async fn filing_pages(
  root : String,
  url : String,
  expected : String,
  offline : Bool,
) -> Array[String] {
  break_pages(cited_text(root, url, expected, offline))
}

///|
/// Small catalogue of original filing pages. Use the verified body already
/// on disk, never open a URL supplied in the request.
fn model_pages(text : String) -> Array[Json] {
  let examples : Array[(Int32, Json)] = []
  for page, block in text.split("\u{000c}").to_array() {
    if ![
        "芯片", "传感器", "产品型号", "驱动IC", "微控制器", "处理器",
        "二极管", "晶体管", "存储器",
      ].any(t => block.contains(t)) {
      continue
    }
    let line = block.to_owned().replace_all(old="\n", new="")
    let mut best = 0
    let mut fragment = ""
    let mut i = 0
    while i < line.length() {
      guard line[i] >= 65 && line[i] <= 90 else {
        i += 1
        continue
      }
      let start = i
      while i < line.length() && line[i] >= 65 && line[i] <= 90 {
        i += 1
      }
      let prefix = line[start:i].to_owned()
      let number = i
      while i < line.length() && line[i] >= 48 && line[i] <= 57 {
        i += 1
      }
      guard prefix.length() is (1..<=5) &&
        (i - number) is (3..<=8) &&
        ![
          "ZL", "CN", "ISO", "IEC", "IATF", "USD", "GB", "TW", "KR", "HK", "GR",
          "RD", "QC", "US", "DA", "DW", "EN",
        ].contains(prefix) else {
        continue
      }
      let section = line[(start - 124).max(0):(i + 158).min(line.length())].to_owned()
      if ![
          "芯片", "传感器", "型号", "驱动", "产品", "处理器", "晶体管",
          "存储器",
        ].any(t => section.contains(t)) {
        continue
      }
      let mut score = 1
      for
        t in [
          "芯片", "传感器", "型号", "客户", "供应", "量产", "采用",
          "应用", "工艺", "晶圆", "封装", "销售", "产品",
        ] {
        if section.contains(t) {
          score += 1
        }
      }
      if score > best {
        best = score
        fragment = section
      }
    }
    if best > 0 {
      examples.push((best, { "page": page + 1, "text": fragment }))
    }
  }
  examples.sort_by((a, b) => b.0.compare(a.0))
  [
    for (_, row) in examples[:examples.length().min(4)] => row
  ]
}

///|
/// Reopen a set of cited filings with new keywords. Empty terms select
/// pages with likely product numbers for an initial exploration.
/// ```moonbit nocheck
/// let result = @datasets.revisit(root, { "files": [], "terms": [] })
/// ```
pub async fn revisit(root : String, query : Json) -> Json {
  if query is { "focus": "facility-address", "terms": terms, .. } {
    return facility_shelf(root, terms)
  }
  if query is { "focus": "facility-operations", "terms": terms, .. } {
    return facility_shelf(root, terms, operations=true)
  }
  guard query is { "files": Array(files), "terms": words, .. } &&
    files.length() <= 96 else {
    fail("Expected a filing shelf")
  }
  let terms : Array[String] = @json.from_json(words)
  guard terms.length() <= 8 && terms.iter().all(t => t.length() is (2..<=32)) else {
    fail("Invalid shelf terms")
  }
  let failures = []
  let seen = Set([])
  let docs : Array[(Int32, Json)] = []
  let mut attempts = 0
  for file in files {
    guard file
      is {
        "url": String(url),
        "code": String(code),
        "title": String(title),
        "issuer": String(issuer),
        "date": String(day),
        "digest": String(hash),
        ..
      } &&
      (
        url.has_prefix("https://static.cninfo.com.cn/finalpage/") ||
        url.has_prefix("https://pdf.dfcfw.com/pdf/")
      ) &&
      digits(code) &&
      code.length() == 6 &&
      is_digest(hash) else {
      fail("Expected cited issuer PDF")
    }
    if seen.contains(hash) {
      continue
    }
    attempts += 1
    let body = cited_text(root, url, hash, true) catch {
      _ => {
        failures.push(url)
        continue
      }
    }
    seen.insert(hash)
    let slices = if terms.is_empty() {
      model_pages(body)
    } else {
      passages(body, terms)
    }
    // A previous quotation may have cut a table in half. Restore the
    // adjacent physical pages without clipping away their year headers.
    if !terms.is_empty() &&
      file is { "near": Number(page, ..), .. } &&
      page >= 1 &&
      page <= 10000 &&
      page.floor() == page {
      let blocks = body.split("\u{000c}").to_array()
      let pivot = page.to_int()
      if pivot <= blocks.length() {
        for n in (pivot - 1).max(1)..<=(pivot + 1).min(blocks.length()) {
          let row = blocks[n - 1].to_owned().replace_all(old="\n", new="")
          if !row.is_blank() {
            let excerpt = if row.length() <= 1250 {
              row
            } else if n < pivot {
              row[row.length() - 1250:].to_owned()
            } else {
              row[:1250].to_owned()
            }
            let line : Json = { "page": n, "text": redact_numbers(excerpt) }
            if slices.search_by(s => {
                s is { "page": Number(i, ..), .. } && i == n.to_double()
              })
              is Some(idx) {
              if row.length() <= 1250 {
                slices[idx] = line
              }
            } else {
              slices.push(line)
            }
          }
        }
      }
    }
    if slices.is_empty() {
      continue
    }
    let mut score = 0
    for row in slices {
      if row is { "text": String(text), .. } {
        for i, word in terms {
          if text.contains(word) {
            score += if i == 0 { 10 } else { 1 }
          }
        }
      }
    }
    if terms.is_empty() {
      score = slices.length()
    }
    docs.push(
      (
        score,
        {
          "code": code,
          "issuer": issuer,
          "title": title,
          "date": day,
          "url": url,
          "digest": hash,
          "passages": slices,
        },
      ),
    )
  }
  docs.sort_by((a, b) => b.0.compare(a.0))
  let cap = if terms.is_empty() { 16 } else { 5 }
  {
    "index": "archive",
    "index_digest": digest(Json(files).stringify()),
    "attempts": attempts,
    "failures": failures,
    "matches": docs.length(),
    "documents": [
      for (_, d) in docs[:cap.min(docs.length())] => d
    ],
  }
}
