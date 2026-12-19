///|
/// Keep cell and block boundaries. A text mention elsewhere cannot supply
/// a missing column in the winning row.
fn award_text(html : String, spaces~ : Bool = false) -> String {
  let b = StringBuilder()
  let mut skip = false
  for chunk in html.split("<") {
    guard chunk.find(">") is Some(i) else { continue }
    let tag = chunk[:i].to_owned().to_lower()
    if tag.has_prefix("style") || tag.has_prefix("script") {
      skip = true
    }
    if tag == "/style" || tag == "/script" {
      skip = false
    }
    if skip {
      continue
    }
    if tag == "/td" || tag == "/th" {
      b.write_string("|")
    }
    if tag == "/tr" {
      b.write_string("#")
    }
    if tag == "/div" || tag == "/p" || tag.has_prefix("br") {
      b.write_string("\n")
    }
    for c in chunk[i + 1:].iter() {
      if spaces || !(c is (' ' | '\t' | '\n' | '\r' | '　' | '\u{a0}')) {
        b.write_char(c)
      }
    }
  }
  b
  .to_string()
  .replace_all(old="&nbsp;", new="")
  .replace_all(old="&#160;", new="")
  .replace_all(old=":", new="：")
}

///|
fn paired_table(s : String, region : String, buyer : String) -> Award? {
  let rows = s.replace_all(old="\n", new="").split("#").to_array()
  for i in 0..<(rows.length() - 1) {
    let header = rows[i].split("|").to_array()
    guard header.search_by(c => {
        c.has_suffix("供应商名称") && !c.contains("未中标")
      })
      is Some(n) &&
      header.search_by(c => c.has_suffix("供应商地址")) is Some(a) else {
      continue
    }
    let cells = rows[i + 1].split("|").to_array()
    guard cells.length() == header.length() &&
      cells[n].length() > 1 &&
      cells[a].length() > 3 else {
      continue
    }
    if i + 2 < rows.length() {
      let extra = rows[i + 2].split("|").to_array()
      if extra.length() == header.length() &&
        !extra[n].is_empty() &&
        !extra[a].is_empty() {
        return None
      }
    }
    let mut amount = "未提取"
    for j, h in header {
      if h.contains("金额") &&
        h.contains("元") &&
        !cells[j].contains("元") &&
        cells[j].iter().all(c => c is ('0'..<='9' | '.' | ',')) &&
        !cells[j].is_empty() {
        amount = cells[j].to_owned() +
          (if h.contains("万元") { "万元" } else { "元" })
      }
    }
    return Some({
      supplier: cells[n].to_owned(),
      address: cells[a].to_owned(),
      amount,
      region,
      buyer,
    })
  }
  None
}

///|
fn labeled_value(s : String, key : String) -> String {
  guard s.find(key) is Some(index) else { return "" }
  let text = s[index + key.length():].trim()
  let mut stop = text.length()
  for end in ["\n", "|", "#", "（招标文件编号", "二、", "三、"] {
    if text.find(end) is Some(i) {
      stop = stop.min(i)
    }
  }
  text[:stop].trim().to_owned()
}

///|
fn paired_fields(s : String, region : String, buyer : String) -> Award? {
  guard s.find("供应商名称：") is Some(i) &&
    !s[i + 6:].contains("供应商名称：") &&
    s.split("供应商地址：").count() == 2 else {
    return None
  }
  let win = s[i:].to_owned()
  guard win.find("供应商地址：") is Some(j) &&
    j <= 160 &&
    !win[:j].contains("采购人") &&
    !win[:j].contains("代理机构") &&
    !win[:j].contains("四、") else {
    return None
  }
  let amount = labeled_value(win, "中标（成交）金额：")
  Some({
    supplier: labeled_value(win, "供应商名称："),
    address: labeled_value(win, "供应商地址："),
    amount: if amount.contains("元") {
      amount
    } else {
      "未提取"
    },
    region,
    buyer,
  })
}

///|
fn parse_award(
  html : String,
  id : String,
  title : String,
  date : String,
  url : String,
  region : String,
) -> Row raise {
  guard valid_award_url(url, id, date) &&
    !["更正", "终止", "失败", "废标", "流标", "候选人", "撤销"].any(t => {
        title.contains(t)
      },
    ) else {
    fail("Invalid award metadata")
  }
  let s = award_text(html)
  guard s.contains(
      title.replace_all(old=" ", new="").replace_all(old=":", new="："),
    ) &&
    s.contains("发布时间：" + date) else {
    fail("Unmatched publication")
  }
  let plain = s.replace_all(old="|", new="\n").replace_all(old="#", new="\n")
  let project = labeled_value(plain, "项目编号：")
  guard clean_field(project, 128) &&
    project.iter().any(c => c is ('0'..<='9')) &&
    !project.contains("名称") else {
    fail("Missing project number")
  }
  let label = labeled_value(plain, "采购人名称：")
  let buyer = if clean_field(label, 90) && !label.contains("地址") {
    label
  } else {
    "未提取"
  }
  let block = if s.find("四、主要标的") is Some(i) {
    s[:i].to_owned()
  } else {
    s
  }
  guard !block.contains("未中标供应商") &&
    !block.contains("未成交供应商") else {
    fail("Ambiguous award block")
  }
  let award = match paired_table(block, region, buyer) {
    Some(a) => a
    None => {
      guard paired_fields(block, region, buyer) is Some(a) else {
        fail("Missing supplier pair")
      }
      a
    }
  }
  guard award.supplier.contains("公司") ||
    award.supplier.has_suffix("厂") ||
    award.supplier.has_suffix("中心") ||
    award.supplier.has_suffix("研究院") else {
    fail("Unknown institution")
  }
  {
    id,
    title,
    published_on: date,
    source_id: project,
    kind: "supplier_award",
    excerpt: award.excerpt(),
    url,
    sha256: digest(html),
  }
}
