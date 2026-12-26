///|
test "review counts exclusive new fields once and separates leads, disputes and shared reads" {
  let packet : Json = {
    "inspection": {
      "route": "寻找新来源",
      "pages": ["x", "y"],
      "coverage": [[0, 1], [1, 1]],
      "session": "s",
    },
  }
  let r : CollectionReview = {
    session: "s",
    targets: [1, 2],
    baseline: [(0, "地址")],
    shared: ["y"],
    reviewed: [
      (1, "地址", "x", "fact"),
      (1, "地址", "x", "fact"),
      (1, "产能", "x", "fact"),
      (0, "地址", "x", "fact"),
      (0, "产能", "x", "fact"),
      (2, "产能", "y", "fact"),
      (-1, "资料", "x", "candidate"),
      (-1, "工艺", "x", "candidate"),
      (2, "冲突", "x", "dispute"),
    ],
  }
  assert_true(
    knowledge_gain(packet, r)
    is {
      "newRows": [1],
      "newFields": [[1, "地址"], [1, "产能"], [0, "产能"]],
      "shared": 1,
      "repeated": 2,
      "disputedRows": 1,
      "candidatePages": 1,
      ..
    },
  )
  assert_true(
    knowledge_gain(packet, { ..r, reviewed: [], })
    is { "newRows": [], "newFields": [], "verdict": "未补齐字段", .. },
  )
  assert_true(
    (Some(
      knowledge_gain(packet, {
        ..r,
        reviewed: [(0, "地址", "unseen", "fact")],
      }),
    ) catch {
      _ => None
    })
    is None,
  )
}

///|
async test "a new source experiment can recover a name without commissioning a reader" {
  let root = @fs.tmpdir(prefix="new-source")
  defer @fs.rmdir(root, recursive=true)
  let raw =
    #|{"announcements":[{"secCode":"688001","secName":"甲","announcementTitle":"年度报告","adjunctUrl":"finalpage/2025-04-02/123.PDF","announcementId":"123"}]}
  let url = disclosure_pdf().prefix + "finalpage/2025-04-02/123.PDF"
  let body = "甲城同兴制造项目\u{000c}新芯同兴制造\u{000c}"
  for (k, v) in [("index", raw), (url, body)] {
    put_reader(root + "/disclosures", digest(k), v)
    put_reader(root + "/disclosures", digest(k) + ".sha256", digest(v))
  }
  let q : Request = {
    subject: "项目资料",
    kind: "批量查证",
    issuer: "",
    terms: ["新芯"],
    topic: "建设",
  }
  let req : Json = {
    "subject": q.subject,
    "targetIds": [3],
    "context": ["甲城"],
    "seen": [],
    "tried": [],
  }
  let mut turns = 0
  let packet = collection_review(root, "2026-01-01", q, req, false, (_, _) => {
    turns += 1
    (
      {
        "route": "寻找新来源",
        "search": [{ "term": "同兴制造", "i": 0, "kind": "目录" }],
      } : Json)
  })
  assert_eq(turns, 1)
  guard packet
    is {
      "inspection": {
        "session": String(id),
        "route": "寻找新来源",
        "pages": [String(p)],
        ..
      },
      "documents": [{ "passages": [{ "page": 1, .. }], .. }],
      ..
    } else {
    fail("Only the new alias window should be returned")
  }
  let review : Json = {
    "kind": "批量回评",
    "session": id,
    "targets": [3],
    "baseline": [],
    "shared": [],
    "reviewed": [[3, "进度", p, "fact"]],
  }
  let mark = discover(root, "2026-01-01", review, false)
  assert_true(mark is { "newRows": [3], "newFields": [[3, "进度"]], .. })
  assert_eq(mark, discover(root, "2026-01-01", review, true))
  assert_true(
    last_experiment(root, q) is { "outcome": { "newRows": [3], .. }, .. },
  )
  assert_eq(
    packet,
    collection_review(root, "2026-01-01", q, req, true, (_, _) => {
      fail("offline")
    }),
  )
}

///|
test "adapter cannot invent a file, override its transport or change its keyword" {
  assert_eq(
    api_rows("{\"announcements\":null,\"totalAnnouncement\":0}", "").length(),
    0,
  )
  assert_true(
    (Some(
      adapter_args("full", "甲城", 2, [
        ("searchkey", "乙城"),
        ("pageNum", "2"),
        ("pageSize", "20"),
      ]),
    ) catch {
      _ => None
    })
    is None,
  )
  assert_true(
    (Some(adapter_args("issuer", "688001", 1, [("url", "other")])) catch {
      _ => None
    })
    is None,
  )
  assert_true(
    (Some(
      adapter_args("full", "甲城", 1, [
        ("searchkey", "甲城"),
        ("pageNum", "1"),
        ("pageSize", "201"),
      ]),
    ) catch {
      _ => None
    })
    is None,
  )
  let raw =
    #|{"announcements":[{"secCode":"688001","secName":"甲","announcementTitle":"年度报告","adjunctUrl":"finalpage/2025-04-02/123.PDF","announcementId":"123"}]}
  assert_eq(
    adapter_files(raw, "full", [
      "finalpage/2025-04-02/456.PDF", "https://other.com",
    ]).length(),
    0,
  )
}

///|
async test "adapter compiles, learns from a failed test, uses a real JSON contract and replays without an author" {
  let root = @fs.tmpdir(prefix="interface")
  defer @fs.rmdir(root, recursive=true)
  let term = "甲城"
  let provider = "full"
  let raw =
    #|{"announcements":[{"secCode":"688001","secName":"甲","announcementTitle":"年度报告","adjunctUrl":"finalpage/2025-04-02/123.PDF","announcementId":"123"}]}
  let endpoint = "https://www.cninfo.com.cn/new/fulltextSearch/full"
  for n in [1, 2] {
    let params = [
      ("searchkey", term),
      ("pageNum", n.to_string()),
      ("pageSize", "10"),
    ]
    let day = "2026-01-01"
    let key = endpoint +
      "/" +
      day +
      "/adapter/" +
      digest(Json(params).stringify())
    put_reader(root + "/disclosures", digest(key), raw)
    put_reader(root + "/disclosures", digest(key) + ".sha256", digest(raw))
  }
  let p : DataAdapter = {
    code: [
      "fn params(term : String,page : Int) -> Array[(String,String)] { [(\"searchkey\",term),(\"pageNum\",page.to_string()),(\"pageSize\",\"10\")] }",
      "fn decode(data : Json, _term : String) -> Array[String] { if data is { \"announcements\": [{ \"adjunctUrl\": String(s), .. }], .. } { [s] } else { [] } }",
    ],
    tests: [
      (term, @json.parse(raw), ["finalpage/2025-04-02/123.PDF"]),
      (term, Json::null(), []),
    ],
  }
  let plan : Json = { "provider": provider, "route": "开发接口" }
  let mut turns = 0
  let (files, receipt) = develop_adapter(
    root,
    root,
    "2026-01-01",
    inspection_query(),
    plan,
    [term],
    Set([]),
    [],
    (_, prompt) => {
      turns += 1
      if turns == 1 {
        return Json({
          ..p,
          tests: [(term, Json::null(), ["invented"]), (term, Json::null(), [])],
        })
      }
      assert_true(prompt.contains("样例 0"))
      Json(p)
    },
  )
  assert_eq(turns, 2)
  assert_true(
    receipt
    is {
      "history": [{ "error": _, .. }, { "action": "修订", .. }],
      "passed": 2,
      ..
    },
  )
  assert_eq(files.map(m => m.code), ["688001"])
  assert_true(
    collectors(root, "decode")
    is [{ "kind": "数据接口", "language": "MoonBit", .. }],
  )
  let (again, next) = develop_adapter(
    root,
    root,
    "2026-01-01",
    inspection_query(),
    plan,
    [term],
    Set([]),
    [],
    (_, _) => fail("expected reuse"),
  )
  assert_eq(files.map(m => m.url), again.map(m => m.url))
  assert_true(next is { "history": [{ "action": "复用", .. }], .. })
}
