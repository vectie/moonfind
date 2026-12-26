///|
fn sample_query(kind : String) -> Request {
  {
    kind,
    subject: "晶圆厂",
    issuer: "600001",
    topic: "设备",
    terms: ["设备", "清洗"],
  }
}

///|
test "only independent public links, never search snippets or private services" {
  let co : Company = { site: "www.example.com", english: "Example", }
  let links_html =
    #|<a data-mdurl="http://x.gov.cn/proc/1.html">中标</a>
    #|<a data-mdurl="https://x.gov.cn/proc/1.html">duplicate</a>
    #|<a data-mdurl="https://x.gov.cn.fake.com/a">不可信</a>
    #|<a data-mdurl="https://x.gov.cn@localhost/secret">不可信</a>
    #|<a data-mdurl="https://x.gov.cn:8443/secret">不可信</a>
  assert_eq(links(links_html, sample_query("招投标"), co, true), [
    "https://x.gov.cn/proc/1.html",
  ])
  assert_true(allowed("产品目录", co, "https://www.example.com/"))
  assert_true(!allowed("产品目录", co, "https://example.org/product"))
  for
    ip in [
      "127.0.0.1", "10.1.0.1", "172.30.0.1", "192.168.1.1", "169.254.169.254", "100.64.0.1",
    ] {
    assert_true(!public_ipv4(ip))
  }
  assert_eq(
    supplements(
      "<a href='/other.pdf'>甲</a><a href='./local.pdf' download='晶圆厂报告'>正文</a><a href='../wrong.pdf'>父目录</a>",
      "https://y.gov.cn/docs/a.htm",
      subject="晶圆厂",
    ),
    ["https://y.gov.cn/docs/local.pdf", "https://y.gov.cn/other.pdf"],
  )
  assert_eq(
    supplements(
      "<a href=\"/a.pdf\">表</a><a href=\"https://x.gov.cn/out.pdf\">外站</a>",
      "https://y.gov.cn/a.htm",
    ),
    ["https://y.gov.cn/a.pdf"],
  )
}

///|
test "read beyond repeated headings and distinguish permits from an assessment" {
  let co = Company::{ site: "", english: "", }
  let u = "https://district.gov.cn/project"
  let html = "<html><title>晶圆厂环境影响报告</title><body>" +
    "文号与公示日期".repeat(60) +
    "项目位于甲区工业路26号，拟建一条生产线。</body></html>"
  assert_true(
    page_record(sample_query("环评"), co, html, u)
    is Some({ "passages": [{ "text": String(s), .. }], .. }) &&
    s.contains("工业路26号"),
  )
  assert_true(
    page_record(
      sample_query("环保验收"),
      co,
      html + "<p>供电工程竣工验收</p>",
      u,
    )
    is None,
  )
  for kind in ["排污许可", "环保验收"] {
    let q = sample_query(kind)
    assert_true(allowed(kind, co, u))
    assert_false(allowed(kind, co, "https://district.gov.cn.invalid/x"))
    assert_true(page_record(q, co, html, u) is None)
    assert_true(
      page_record(q, co, html + "<p>晶圆厂" + kind + "公示</p>", u)
      is Some(_),
    )
  }
}

///|
test "read the actual document, retain the project and separate its stage" {
  let co : Company = { site: "www.example.com", english: "Example", }
  let u = "https://district.gov.cn/project"
  let html = "<html><title>项目拟批</title><body>晶圆厂环境影响报告表拟批准公示：" +
    "晶圆清洗设备".repeat(25) +
    "</body></html>"
  assert_true(
    page_record(sample_query("环评"), co, html, u)
    is Some(
      {
        "code": "web-district.gov.cn",
        "passages": [{ "text": String(body), .. }],
        ..
      },
    ) &&
    body.contains("拟批准"),
  )
  assert_true(page_record(sample_query("招投标"), co, html, u) is None)
  assert_true(page_record(sample_query("客户认证"), co, html, u) is None)
  assert_true(page_record(sample_query("专利"), co, html, u) is None)
  assert_eq(unescape("&#x6676;&#22278;"), "晶圆")
}

///|
test "affiliation search excludes the city and fuzzy matches" {
  assert_eq(affiliation_key("Shanghai FooChip Technology Co. Ltd."), "FooChip")
  let item : Json = {
    "message": {
      "items": [
        {
          "title": ["An imager"],
          "DOI": "10.1/1",
          "author": [
            { "affiliation": [{ "name": "FooChip Technology,Shanghai" }] },
          ],
        },
        {
          "title": ["Another imager"],
          "DOI": "10.1/2",
          "author": [{ "affiliation": [{ "name": "FooChipX,Shanghai" }] }],
        },
      ],
    },
  }
  let rows = papers(item, "FooChip", sample_query("论文"))
  assert_eq(rows.length(), 1)
  assert_true(rows[0] is { "url": "https://doi.org/10.1/1", .. })
}

///|
async test "a later question reuses the same publisher and the captured page" {
  let root = @fs.tmpdir(prefix="origins")
  defer @fs.rmdir(root, recursive=true)
  let epoch = "2026-12-19"
  let q = sample_query("环评")
  let url = "https://p.gov.cn/page"
  let raw = "<html><title>项目</title><body>晶圆厂环境影响报告表拟批准公示：" +
    "清洗设备".repeat(35) +
    "</body></html>"
  let place = root + "/origins"
  let index = "https://www.so.com/s"
  for topic in ["设备", "清洗"] {
    ignore(
      read_index(
        place,
        epoch,
        index,
        "site:gov.cn 晶圆厂 环境影响 " + topic,
        fn() {
          if topic == "设备" {
            "<a data-mdurl=\"" + url + "\">线索</a>"
          } else {
            "<a>无返回</a>"
          }
        },
      ),
    )
  }
  ignore(
    read_index(place, epoch, index, "site:gov.cn 晶圆厂 环境影响", fn() {
      "empty"
    }),
  )
  ignore(read_index(place, epoch, url, "html", fn() { raw }))
  let first = discover(root, epoch, Json(q), false)
  assert_true(first is { "documents": [_], "reused": [], .. })
  let follow = discover(root, epoch, Json({ ..q, topic: "清洗", }), false)
  assert_true(follow is { "reused": [String(u)], .. } && u == url)
  assert_eq(discover(root, epoch, Json(q), true), first)
  assert_true(origins(root, "环评") is [_])
}

///|
test "queries choose direct directories and redact contact numbers" {
  let q = sample_query("招投标")
  let co : Company = { site: "", english: "", }
  let raw =
    #|{"code":200,"data":{"records":[{"title":"晶圆厂建设项目","url":"/information/deal/html/a/0001/0101/20251231/example.html"},{"title":"晶圆厂","url":"https://not-allowed.example/"}]}}
  assert_eq(directory_urls(raw, q, co), [
    "https://www.ggzy.gov.cn/information/deal/html/a/0001/0101/20251231/example.html",
  ])
  assert_eq(
    redact_numbers("电话13800000000，申请号202211111111"),
    "电话[电话略]，申请号202211111111",
  )
  assert_eq(affiliation_key("Tianshui Huatian Technology Co., Ltd."), "Huatian")
  assert_eq(affiliation_key("Wafer Level Chip Scale Package"), "")
}

///|
test "public patent text must name both applicant and publication" {
  let url = "https://patentimages.storage.googleapis.com/ab/cd/CN123456789A.pdf"
  let record = "国家知识产权局(10)申请公布号CN123456789A(71)申请人晶圆厂(54)发明名称清洗设备" +
    "清洗设备".repeat(22)
  let q = sample_query("专利")
  let co : Company = { site: "", english: "", }
  assert_true(
    page_record(q, co, record, url)
    is Some({ "issuer": "专利公开文本", .. }),
  )
  assert_true(
    page_record(q, co, record, url.replace_all(old="789A", new="789B")) is None,
  )
  assert_true(
    page_record({ ..q, subject: "清洗设备", }, co, record, url) is None,
  )
}

///|
async test "patent report resolves the application, checks the origin and follows the PDF" {
  assert_eq(patent_number("申请号CN202210772047.4"), None)
  let report = "晶圆厂授权公告号CN123456789B，申请公布号为CN123456789A，" +
    "清洗设备".repeat(30)
  assert_eq(patent_number(report), Some("CN123456789A"))
  let root = @fs.tmpdir(prefix="patent-follow")
  defer @fs.rmdir(root, recursive=true)
  let epoch = "2026-12-19"
  let cache = root + "/origins"
  let q = sample_query("专利")
  let press = "https://finance.sina.com.cn/example.shtml"
  let record = "https://patents.google.com/patent/CN123456789A/zh"
  let pdf = "https://patentimages.storage.googleapis.com/ab/cd/CN123456789A.pdf"
  ignore(
    read_index(
      cache,
      epoch,
      "https://search.sina.com.cn/api/news",
      "晶圆厂 专利",
      fn() {
        (
          {
            "code": 0,
            "data": { "list": [{ "title": "晶圆厂", "url": press }] },
          } : Json).stringify()
      },
    ),
  )
  ignore(
    read_index(cache, epoch, press, "html", fn() {
      "<html><title>公告</title><body>" + report + "</body></html>"
    }),
  )
  ignore(
    read_index(cache, epoch, record, "html", fn() {
      "<meta name=\"citation_pdf_url\" content=\"" + pdf + "\">"
    }),
  )
  ignore(
    read_index(cache, epoch, pdf, "html", fn() {
      "国家知识产权局(10)申请公布号CN123456789A(71)申请人晶圆厂(54)发明名称清洗设备" +
      "清洗设备".repeat(22)
    }),
  )
  let r = discover(root, epoch, Json(q), false)
  assert_true(
    r
    is {
      "failures": [],
      "documents": [_, { "url": String(u), "issuer": "专利公开文本", .. }],
      ..
    } &&
    u == pdf,
  )
  assert_eq(discover(root, epoch, Json(q), true), r)
}
