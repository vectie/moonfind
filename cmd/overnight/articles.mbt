///|
/// Fixed before outcome joins. Coverage is selective even when retrieval succeeds.
fn substantive(e : Event) -> Bool {
  e.source == "filing" &&
  [
    "中标", "合同", "签署", "合作", "控制权", "变更控制人", "停复牌",
    "预增", "业绩预告", "重大资产重组", "定点", "供货", "产销",
    "复产", "停产", "订单", "许可", "获批", "投产", "股权收购", "要约收购",
    "取得批复", "通过认证", "产品价格", "新产品", "临床试验",
  ].any(t => e.title.contains(t)) &&
  ![
    "法律意见", "核查", "财务顾问", "专项", "持续督导", "摘要",
    "报告书", "回复函", "独立董事", "评估报告",
  ].any(t => e.title.contains(t))
}

///|
fn article_url(id : String) -> String raise {
  guard id.has_prefix("AN") && id[2:].iter().all(c => c is ('0'..<='9')) else {
    fail("Bad id")
  }
  "https://pdf.dfcfw.com/pdf/H2_" + id + "_1.pdf"
}

///|
async fn body_event(root : String, event : Event) -> Event {
  let url = article_url(event.id)
  let pdf = root + "/" + event.id + ".pdf"
  if !@fs.exists(pdf) {
    @async.sleep(240)
    let response = @shell.Cmd("curl", [
      "--disable",
      "--proto",
      "=https",
      "--fail",
      "--silent",
      "--show-error",
      "--connect-timeout",
      "6",
      "--max-time",
      "30",
      "--retry",
      "2",
      "--max-filesize",
      "16000000",
      "--output",
      pdf + ".partial",
      url,
    ]).output()
    response.check()
    @fs.rename(pdf + ".partial", pdf, replace=true)
  }
  let page = @shell.Cmd("pdftotext", ["-raw", pdf, "-"]).output(
    max_output_bytes=4000000,
  )
  page.check()
  let text = page
    .stdout()
    .replace_all(old=" ", new="")
    .replace_all(old="\n", new="")
  guard event.codes.any(c => text.contains(c[:6].to_owned())) else {
    fail("No issuer code in body")
  }
  { ..event, source: "body", title: text, link: url, }
}

///|
async fn articles(
  root : String,
  index : String,
  output : String,
  extra~ : Bool = false,
  follow~ : String = "",
) -> Unit {
  @fs.mkdir(root, recursive=true, allow_exist=true, permission=0o700)
  guard @json.parse(@fs.read_file(index).text()) is { "events": entries, .. } else {
    fail("Missing events")
  }
  let docs : Array[Event] = @json.from_json(entries)
  let terms = Set([])
  let known = Set([])
  if !follow.is_empty() {
    guard @json.parse(@fs.read_file(follow).text()) is Array(plans) else {
      fail("No registered searches")
    }
    for p in plans {
      guard p is { "request": q, .. } else { fail("Missing search") }
      for word in words(q, "filing") + words(q, "product") + words(q, "body") {
        if word.length() >= 4 {
          terms.insert(word)
        }
      }
    }
    for e in docs {
      if e.source == "body" {
        known.insert(e.id)
      }
    }
  }
  let selected = docs.filter(e => {
    if !follow.is_empty() {
      e.source == "filing" &&
      !known.contains(e.id) &&
      terms.iter().any(s => e.title.contains(s)) &&
      ![
        "法律意见", "核查意见", "报告书", "评估报告", "律师事务所",
        "专项说明",
      ].any(s => e.title.contains(s))
    } else if extra {
      e.source == "filing" &&
      !substantive(e) &&
      [
        "经营数据", "销售简报", "销售情况", "销售数据", "新签",
        "交付", "项目进展", "收到补助", "计入当期", "补助", "承包",
        "履约", "验收", "收款", "处置资产", "资产处置", "征收补偿",
        "业绩承诺", "经营情况", "项目投资", "主要业务", "收到货款",
        "取得订单", "终止交易", "终止筹划", "控制权变更", "收购股权",
        "收购资产", "澄清", "重大事项", "项目落地", "取得药品",
        "交易进展", "产品获", "量产",
      ].any(t => e.title.contains(t)) &&
      ![
        "律师", "核查", "法律意见", "报告书", "审计报告", "财务顾问",
        "专项", "评估报告", "持续督导", "独立董事", "回复函", "议事规则",
      ].any(t => e.title.contains(t))
    } else {
      substantive(e)
    }
  })
  let pages = Array::make(selected.length(), Json::null())
  let missing : Array[String] = []
  // Claim before yielding. A large PDF should not serialize the rest of
  // its original lane. Keep aligned output even when downloads finish late.
  let mut cursor = 0
  @async.with_task_group(g => {
    for _ in 0..<3 {
      g.spawn_bg(() => {
        while cursor < selected.length() {
          let i = cursor
          cursor += 1
          let e = selected[i]
          try {
            pages[i] = @json.to_json(body_event(root, e))
          } catch {
            err => {
              println(e.id + " " + err.to_string())
              missing.push(e.id)
            }
          }
        }
      })
    }
  })
  missing.sort()
  let data : Json = {
    "requested": selected.length(),
    "missing": missing,
    "events": pages.filter(x => !(x is Null)),
  }
  save(output, data.stringify())
}
