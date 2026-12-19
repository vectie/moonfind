///|
fn inspection_query() -> Request {
  {
    kind: "项目查证",
    issuer: "600001",
    subject: "试验企业",
    topic: "地审（2021）三号",
    terms: ["探针台", "建设地点"],
  }
}

///|
fn inspection_draft(audit : String) -> Json {
  {
    "reason": "测试独立漏读诊断",
    "code": [
      "fn audit(s : String) -> Bool { " + audit + " }",
      "fn collect(rows : Array[String], terms : Array[String], links : Bool, depth : Int) -> Array[Int] {",
      "  let out : Array[Int] = []",
      "  for i, s in rows {",
      "    if links { if audit(s) { out.push(i) } } else if s.contains(\"探针台\") { out.push(i) }",
      "  }",
      "  out",
      "}",
    ],
    "tests": [
      { "html": "<p>[PDF] 探针台</p>", "expect": "探针台" },
      { "html": "<p>其他</p>", "expect": "" },
    ],
  }
}

///|
async test "the blind reviewer teaches the detector missed rows, checks a negative and survives loss of the author" {
  let root = @fs.tmpdir(prefix="detect")
  defer @fs.rmdir(root, recursive=true)
  let q = inspection_query()
  let samples = [
    "[PDF] 甲厂探针台", "[表格] 乙厂机台清单", "[API] 年会通知",
    "[OCR] 保留样例",
  ]
  let mut turns = 0
  let res = self_improve(root, root + "/job", q, samples, [0], (_, prompt) => {
    turns += 1
    match turns {
      1 => {
        assert_true(prompt.contains("乙厂机台清单"))
        ({ "gap": "检查设备同义词", "keep": [0, 1], "skip": [2] } : Json)
      }
      2 => {
        assert_true(
          !prompt.contains("乙厂机台清单") &&
          !prompt.contains("年会通知"),
        )
        inspection_draft("s.contains(\"MISS\")")
      }
      _ => {
        assert_true(prompt.contains("漏选复测"))
        inspection_draft(
          "s.contains(\"MISS\") && (s.contains(\"探针台\") || s.contains(\"机台\"))",
        )
      }
    }
  })
  assert_eq(turns, 3)
  assert_eq(res.chosen, [0, 1])
  assert_true(
    res.report
    is {
      "history": [
        { "accepted": false, .. },
        { "accepted": true, "repairs": 1, "recovered": 2, .. },
      ],
      ..
    },
  )
  let next = self_improve(root, root + "/job2", q, samples, [0], (_, _) => {
    fail("offline")
  })
  assert_eq(next.chosen, [0, 1])
  assert_true(next.report is { "history": [{ "action": "复用", .. }], .. })
}

///|
async test "a reviewer cannot promote an invented citation or label a row both ways" {
  let q = inspection_query()
  for
    answer in [
      ({ "gap": "", "keep": [0, 1], "skip": [0] } : Json),
      { "gap": "", "keep": [0, 2], "skip": [1] },
      { "gap": "", "keep": [0, 0], "skip": [1] },
    ] {
    try examine("", q, ["A", "B"], (_, _) => answer) catch {
      _ => continue
    } noraise {
      _ => fail("bad probe")
    }
  }
}

///|
test "API schema variants retain issuer and exclude forged destinations" {
  let primary : Json = {
    "announcements": [
      {
        "secName": "公司",
        "secCode": "600001",
        "announcementTitle": "公告",
        "adjunctUrl": "finalpage/2023-01-01/123.PDF",
        "announcementId": "123",
      },
      {
        "secName": "公司",
        "secCode": "600001",
        "announcementTitle": "危险",
        "adjunctUrl": "https://evil.example/1.pdf",
        "announcementId": "1",
      },
    ],
  }
  let secondary : Json = {
    "data": {
      "list": [
        {
          "art_code": "AN20230501",
          "notice_date": "2023-05-01",
          "title": "测试公告",
          "codes": [{ "stock_code": "600001", "short_name": "公司" }],
        },
      ],
    },
  }
  let one = api_rows(primary.stringify(), "600001")
  let two = api_rows(secondary.stringify(), "600001")
  assert_eq(one.length(), 1)
  assert_true(one[0].url.has_prefix("https://static.cninfo.com.cn/"))
  assert_true(two[0].url.has_prefix("https://pdf.dfcfw.com/"))
  assert_true(api_rows(secondary.stringify(), "600002").is_empty())
}

///|
async test "multiline table and image evidence retain page and OCR cannot become a citation" {
  let q = inspection_query()
  let src : Material = {
    kind: "PDF",
    page: 8,
    url: "https://static.cninfo.com.cn/sample.pdf",
    code: q.issuer,
    hash: "content",
    text: "",
    title: "测试",
    issuer: "甲厂",
    date: "",
  }
  let rows = page_windows(
    src, "项目   设备\n一期   探针台\n       一台", q,
  )
  assert_eq(rows[0].kind, "表格")
  assert_eq(rows[0].page, 8)
  let fragment = "探针台\n设备\n三\n四\n延伸工序"
  assert_true(!page_windows(src, fragment, q)[0].text.contains("延伸工序"))
  assert_true(
    page_windows(src, fragment, q, context=4)[0].text.contains("延伸工序"),
  )
  let scan = { ..src, kind: "OCR", page: 9, text: "易错字", }
  rows.push(scan)
  let result : Assessment = { chosen: [0, 1], program: None, report: {}, }
  let packet = finish_material("", "", q, rows, result, [], [], src)
  assert_true(
    packet
    is {
      "documents": [
        { "passages": [{ "page": 8, "text": String(line), .. }], .. },
      ],
      "inspection": { "scans": [{ "page": 9, .. }], .. },
      ..
    } &&
    line.contains("一期   探针台\n"),
  )
  assert_eq(report_year(q.topic), "2021")
}

///|
test "warnings cannot displace the compiler error in a repair request" {
  let log = "Warning: old syntax\n".repeat(180) + "Error: missing argument"
  assert_eq(reader_failure(log), "Error: missing argument")
}

///|
/// Set MOONFIND_SCAN_SAMPLE to an image-only PDF of the approval table
/// for an end-to-end local OCR check. The ordinary suite needs no network.
async test "image-only PDF enters the local OCR path" {
  guard @env.get_env_var("MOONFIND_SCAN_SAMPLE") is Some(path) else { return }
  let tmp = @fs.tmpdir(prefix="unreadable-pdf")
  defer @fs.rmdir(tmp, recursive=true)
  let url = "https://static.cninfo.com.cn/finalpage/2024-04-20/1.PDF"
  let folder = tmp + "/origins/attachments"
  @fs.mkdir(folder, recursive=true)
  let bytes = @fs.read_file(path).binary()
  let image_path = folder + "/" + digest(url) + ".pdf"
  @fs.write_file(image_path, bytes)
  @fs.write_file(
    image_path + ".sha256",
    @crypto.bytes_to_hex_string(@crypto.sha256(bytes)),
  )
  let trials = []
  let source : Material = {
    kind: "API",
    url,
    title: "scan",
    issuer: "test",
    code: "600001",
    date: "",
    hash: "api",
    page: 0,
    text: "",
  }
  let pages = pdf_material(
    tmp,
    "2026-12-20",
    source,
    { ..inspection_query(), terms: ["技术改造", "05-33", "年产"], },
    false,
    trials,
  )
  assert_true(
    pages.any(p => {
      p.page == 1 &&
      p.kind == "OCR" &&
      (p.text.contains("技术改造") || p.text.contains("05-33"))
    }),
  )
  assert_true(pages.iter().all(p => p.kind == "OCR"))
}

///|
test "document tests retain multiline inputs and require literal expected text" {
  let table : CollectorCase = {
    html: "<p>甲厂<br>封测车间</p>",
    expect: "封测车间",
  }
  let no : CollectorCase = { html: "<p>其他</p>", expect: "", }
  let suite = reader_suite([table, no], windows=true)
  assert_true(suite.contains("甲厂\\n封测车间"))
  try
    reader_suite([{ ..table, expect: "命中原文", }, no], windows=true)
  catch {
    e => assert_true(e.to_string().contains("literal substring"))
  } noraise {
    _ => fail("missing literal")
  }
}

///|
async test "an unsuccessful job can resume from a rejected draft without installing it" {
  let root = @fs.tmpdir(prefix="resume-inspection")
  defer @fs.rmdir(root, recursive=true)
  let samples = [
    "[PDF] 甲厂探针台", "[表格] 乙厂机台清单", "[API] 年会通知",
  ]
  let q = inspection_query()
  let labels : Json = {
    "gap": "复核机台同义词",
    "keep": [0, 1],
    "skip": [2],
    "expand": ["车间", "机台"],
  }
  let first = self_improve(root, root + "/job", q, samples, [0], (dir, _) => {
    if dir.has_suffix("/review") {
      labels
    } else {
      inspection_draft("s.contains(\"MISS\") &&")
    }
  })
  assert_true(first.program is None)
  assert_true(
    first.report
    is {
      "task": { "expand": ["车间", "机台"], .. },
      "error": String(_),
      ..
    },
  )
  assert_true(!@fs.exists(root + "/origins/moonbit/" + digest("documents-v1")))
  let next = self_improve(root, root + "/job", q, samples, [0], (dir, prompt) => {
    if dir.has_suffix("/review") {
      return labels
    }
    assert_true(prompt.contains("fn audit(") && prompt.contains("Error:"))
    inspection_draft(
      "s.contains(\"MISS\") && (s.contains(\"探针台\") || s.contains(\"机台\"))",
    )
  })
  assert_eq(next.chosen, [0, 1])
  assert_true(
    next.report
    is { "history": [{ "action": "修订", "accepted": true, .. }], .. },
  )
}

///|
async test "try an older document program before commissioning code and remember it for this topic" {
  let root = @fs.tmpdir(prefix="topic-inspection")
  defer @fs.rmdir(root, recursive=true)
  let base = root + "/origins/moonbit"
  let q = inspection_query()
  let samples = ["[PDF] 探针台", "[表格] 清单 机台", "[API] 年会"]
  let earlier : Collector = @json.from_json(
    inspection_draft(
      "s.contains(\"MISS\") && (s.contains(\"探针台\") || s.contains(\"机台\"))",
    ),
  )
  let recent : Collector = @json.from_json(
    inspection_draft("s.contains(\"MISS\") && s.contains(\"探针台\")"),
  )
  install_reader(base, "documents-v1", earlier)
  install_reader(base, "documents-v1", recent)
  let mut turns = 0
  let result = self_improve(root, root + "/job", q, samples, [0], (_, _) => {
    turns += 1
    ({ "gap": "机台", "keep": [0, 1], "skip": [2] } : Json)
  })
  assert_eq(turns, 1)
  assert_eq(result.chosen, [0, 1])
  let offline = self_improve(root, root + "/job2", q, samples, [0], (_, _) => {
    fail("offline")
  })
  assert_eq(offline.chosen, result.chosen)
}
