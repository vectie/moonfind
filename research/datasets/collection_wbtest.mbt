///|
test "a mirrored PDF shares one page slot while distinct index links remain eligible" {
  let a = { ..trial_volume().source, page: 24, }
  let b = { ..a, url: "https://example.org/other.pdf", }
  let pages = interleave([[a, b, { ..b, page: 25, }]], 2)
  assert_eq(pages.map(m => m.page), [24, 25])
  let urls = interleave(
    [[{ ..a, kind: "API", page: 0, }, { ..b, kind: "API", page: 0, }]],
    2,
  )
  assert_eq(urls.map(m => m.url), [a.url, b.url])
}

///|
test "full-text suggestions are bounded and cannot supply links or change the document route" {
  let q = inspection_query()
  let input : CollectionInput = {
    context: ["甲市", "乙市"],
    seen: [],
    tried: ["已查"],
  }
  let plan : Json = {
    "search": [
      { "i": 1, "term": "已查" },
      { "i": 0, "term": "https://example.org" },
      { "i": -1, "term": "错误下标" },
      { "i": 0, "term": "探针台" },
      { "i": 0, "term": "乙厂", "kind": "环评" },
      { "i": 1, "term": "乙厂" },
      { "i": 1, "term": "丙厂", "kind": "批量查证" },
    ],
  }
  assert_eq(collection_terms(plan, q, input), [
    (0, "乙厂", "环评"),
    (1, "丙厂", "公告"),
  ])
  let original : Json = {
    "documents": [
      {
        "code": "web-example.gov.cn",
        "title": "批复",
        "issuer": "example.gov.cn",
        "date": "2026-01-01",
        "digest": "test",
        "url": "https://example.gov.cn/",
        "passages": [
          { "page": 1, "text": "乙厂" },
          { "page": 2, "text": "乙厂一期" },
        ],
      },
    ],
  }
  let parts = collection_notices(original, "环评", Set(["test:1"]))
  assert_eq(parts.length(), 1)
  assert_true(
    collection_document(parts[0])
    is {
      "channel": "环评",
      "passages": [{ "page": 2, "text": "乙厂一期", .. }],
      ..
    },
  )
}

///|
async test "blind collection compiles a repair, reuses it on new pages, then replays with no model" {
  let root = @fs.tmpdir(prefix="recover-collection")
  defer @fs.rmdir(root, recursive=true)
  let raw =
    #|{"announcements":[{"secCode":"688001","secName":"甲","announcementTitle":"年度报告","adjunctUrl":"finalpage/2025-04-02/123.PDF","announcementId":"123","announcementContent":"索引里才有探针台"}]}
  let url = disclosure_pdf().prefix + "finalpage/2025-04-02/123.PDF"
  let text = "甲城新芯探针台\u{000c}乙城新芯目录\u{000c}甲城新芯\n机台清单\u{000c}甲城新芯探针台复查\u{000c}"
  let folder = root + "/disclosures"
  for (key, body) in [("index", raw), (url, text)] {
    put_reader(folder, digest(key), body)
    put_reader(folder, digest(key) + ".sha256", digest(body))
  }
  let q = Request::{
    kind: "批量查证",
    issuer: "",
    subject: "机台登记",
    topic: "生产设备",
    terms: ["新芯", "未读"],
  }
  let first : Json = {
    "context": ["甲城", "乙城"],
    "tried": [],
    "seen": [digest(text) + ":4"],
  }
  let mut turns = 0
  let answer = collection_review(root, "2026-02-01", q, first, false, (
    _,
    prompt,
  ) => {
    turns += 1
    match turns {
      1 => ({ "search": [] } : Json)
      2 => {
        assert_true(
          !prompt.contains("索引里才有") &&
          !prompt.contains("探针台复查"),
        )
        ({ "gap": "列表和别名", "keep": [0, 1], "skip": [2] } : Json)
      }
      3 => {
        assert_true(!prompt.contains("机台清单"))
        inspection_draft("s.contains(\"MISS\")")
      }
      _ =>
        inspection_draft(
          "s.contains(\"MISS\") && (s.contains(\"探针台\") || s.contains(\"机台\"))",
        )
    }
  })
  assert_eq(turns, 4)
  assert_true(
    answer
    is {
      "documents": [
        { "passages": [{ "page": 1, .. }], .. },
        {
          "passages": [{ "page": 3, "text": "甲城新芯机台清单", .. }],
          ..
        },
      ],
      "inspection": { "coverage": [[3, 2], [0, 0]], .. },
      "history": [{ "accepted": false, .. }, { "accepted": true, .. }],
      ..
    },
  )
  let second : Json = {
    "context": ["甲城", "乙城"],
    "tried": [],
    "seen": [digest(text) + ":1", digest(text) + ":3"],
  }
  let reuse = collection_review(root, "2026-02-02", q, second, false, (_, _) => {
    fail("no author")
  })
  assert_true(
    reuse
    is {
      "history": [{ "action": "复用", .. }],
      "documents": [{ "passages": [{ "page": 4, .. }], .. }],
      ..
    },
  )
  let replay = collection_review(root, "2026-02-02", q, second, true, (_, _) => {
    fail("offline")
  })
  assert_eq(replay, reuse)
}

///|
test "zero scores distinguish misses from false positives without returning original examples" {
  let probe : Challenge = @json.from_json({
    "gap": "复查",
    "keep": [0, 1],
    "skip": [2],
    "classes": {
      "0": "甲厂原文",
      "1": "关联材料的补查入口",
      "2": "仅有名称",
    },
  })
  let rows = ["[PDF] 甲厂原文", "[PDF] 乙厂原文", "[PDF] 丙厂原文"]
  assert_eq(score_probe(probe, []), score_probe(probe, [0, 2]))
  let none = selection_errors(probe, rows, [])
  assert_true(
    none
    is {
      "漏选": { "未分类": 1, "关联材料的补查入口": 1, .. },
      ..
    },
  )
  assert_true(!none.stringify().contains("甲厂"))
  assert_true(
    selection_errors(probe, rows, [0, 2])
    is {
      "漏选": { "关联材料的补查入口": 1, .. },
      "误选": { "仅有名称": 1, .. },
      ..
    },
  )
}
