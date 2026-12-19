///|
fn trial_volume() -> Volume {
  let pages = break_pages(
    "序言\u{000c}一 铣削设备 - -\n1 高精机 X-T 台 2 90.00 180.00\n2 小型机 X-K 台 1 45.00 45.00\n二 检测设备 - -\n1 目检机 H2 台 4 1.00 4.00\n页脚\u{000c}合计 - 7 - 229.00\u{000c}",
  )
  {
    pages,
    source: {
      kind: "PDF",
      url: "https://example.org/trial.pdf",
      title: "工程",
      code: "600001",
      date: "2025-11-12",
      issuer: "例厂",
      hash: digest(pages.join("")),
      page: 0,
      text: "",
    },
  }
}

///|
test "an adjacent page total, unit and serial continuity constrain the recovered ledger" {
  let v = trial_volume()
  let t = ledgers(v, 0)[0]
  assert_eq(t.rows.length(), 3)
  assert_eq(t.total_page, 3)
  assert_true(table_integrity(t))
  assert_eq(sections(t), ["铣削设备", "检测设备"])
  assert_true(!table_integrity({ ..t, total: Some(8), }))
  assert_true(!table_integrity({ ..t, total: None, }))
  let other = {
    ..t,
    rows: [t.rows[0], { ..t.rows[1], ordinal: 3, }, t.rows[2]],
  }
  assert_true(!table_integrity(other))
  let swapped = {
    ..t,
    rows: [t.rows[0], { ..t.rows[1], unit: "个", }, t.rows[2]],
  }
  assert_true(!table_integrity(swapped))
  assert_true(edition_signature(t) != edition_signature(swapped))
  assert_true(line_item("1 只有金额 1.23 9.87", 3, 1, "") is None)
}

///|
async test "missed sections produce execution feedback, a compiled repair and reuse without the author" {
  let root = @fs.tmpdir(prefix="ledger")
  defer @fs.rmdir(root, recursive=true)
  let v = trial_volume()
  let t = ledgers(v, 0)[0]
  let plan : ReviewPlan = {
    id: 0,
    reason: "",
    project: "工程",
    terms: ["未提及"],
    subject: "例厂",
    topic: "",
    reports: [],
  }
  let mut n = 0
  let report = learn_table(root, root + "/job", v, t, plan, (_, prompt) => {
    n += 1
    if n > 1 {
      assert_true(prompt.contains("漏读"))
    }
    let word = if n == 1 { "高精机" } else { " 台 " }
    (
      {
        "reason": "按单位识别",
        "code": [
          "fn collect(rows : Array[String], terms : Array[String], links : Bool, depth : Int) -> Array[Int] {",
          "let out : Array[Int] = []",
          "for i,s in rows { if s.contains(\"" + word + "\") {out.push(i)} }",
          "out",
          "}",
        ],
        "tests": [
          { "html": "<p>高精机 台 2</p>", "expect": "高精机" },
          { "html": "<p>合计</p>", "expect": "" },
        ],
      } : Json)
  })
  assert_eq(n, 2)
  assert_true(
    report
    is {
      "balanced": true,
      "count": 7,
      "history": [{ "missed": 2, .. }, { "action": "修订", "missed": 0, .. }],
      ..
    },
  )
  let reused = learn_table(root, root + "/next", v, t, plan, (_, _) => {
    fail("Offline")
  })
  let second = { ..v, source: { ..v.source, url: v.source.url + "2", }, }
  let third = {
    ..v,
    pages: v.pages.map(s => {
      s.replace_all(old="检测设备", new="装配设备")
    }),
  }
  let lib : Library = {
    volumes: [v, second, third],
    catalog: [],
    fingerprint: "",
    unmapped: 0,
    rejected: 0,
  }
  let (editions, controls) = verify_editions(
    lib,
    archive_tables(lib),
    t,
    reused,
  )
  assert_true(editions is [{ "matched": 3, "sameRows": true, .. }])
  assert_true(controls is [{ "matched": 3, "sameRows": false, .. }])
  assert_true(
    reused
    is {
      "balanced": true,
      "history": [{ "action": "复用", "matched": 3, .. }],
      ..
    },
  )
}

///|
async test "only original lines at the cited document and page count and identical schedules are deduplicated" {
  let root = @fs.tmpdir(prefix="usage")
  defer @fs.rmdir(root, recursive=true)
  let v = trial_volume()
  let v2 = { ..v, source: { ..v.source, url: v.source.url + "2", }, }
  let lib : Library = {
    volumes: [v, v2],
    catalog: [],
    fingerprint: "",
    unmapped: 0,
    rejected: 0,
  }
  let tables = archive_tables(lib)
  let t = tables[0]
  let first = past_usage(root, lib, tables, t)
  assert_true(first is { "receipts": 0, .. })
  let record : Json = {
    "documents": [
      {
        "digest": v.source.hash,
        "url": v.source.url,
        "passages": [
          { "text": t.rows[1].raw, "page": 2 },
          { "text": t.rows[0].raw, "page": 1 },
        ],
      },
    ],
  }
  let dir = root + "/origins/packets"
  let name = digest("key")
  put_reader(dir, name, record.stringify())
  put_reader(dir, name + ".sha256", digest(record.stringify()))
  let usage = past_usage(root, lib, tables, t)
  assert_true(
    usage
    is {
      "receipts": 1,
      "seen": 1,
      "unseen": 2,
      "audit": { "schedules": 1, "rows": 3, "inExcerpts": 1, .. },
      ..
    },
  )
  put_reader(dir, name + ".sha256", digest("changed"))
  assert_true(past_usage(root, lib, tables, t) is { "receipts": 0, .. })
}

///|
async test "coverage replay verifies its digest without invoking any author" {
  let root = @fs.tmpdir(prefix="snapshot")
  defer @fs.rmdir(root, recursive=true)
  let path = root + "/origins/coverage/" + digest("ZX91")
  let file = "2025-02-01.json"
  put_reader(path, file, "{}")
  put_reader(path, file + ".sha256", digest("{}"))
  let replay = archive_review(root, "2025-02-01", "ZX91", true, (_, _) => {
    fail("Offline")
  })
  assert_eq(replay.stringify(), "{}")
  put_reader(path, file, "null")
  try
    archive_review(root, "2025-02-01", "ZX91", true, (_, _) => fail("Offline"))
  catch {
    _ => return
  } noraise {
    _ => fail("Accepted a changed snapshot")
  }
}

///|
async test "adjacent process text keeps a source page and rejects out of range citations" {
  let root = @fs.tmpdir(prefix="adjacent")
  defer @fs.rmdir(root, recursive=true)
  let v = {
    ..trial_volume(),
    pages: [
      "检测工序先清洗，再拍照。", "机床调试已经结束。",
    ],
  }
  let lib : Library = {
    volumes: [v],
    catalog: [],
    fingerprint: "",
    unmapped: 0,
    rejected: 0,
  }
  let plan : ReviewPlan = {
    id: 0,
    reason: "",
    project: "试验工程",
    terms: ["验收"],
    subject: "例厂",
    topic: "",
    reports: [],
  }
  let status : Json = { "missing": "装机", "findings": [] }
  let result = reread_archive(
    root,
    lib,
    [],
    plan,
    ledgers(trial_volume(), 0)[0],
    status,
    (dir, prompt) => {
      if dir.has_suffix("/redirect") {
        return { "installation": ["调试"], "process": ["维护"] }
      }
      assert_true(prompt.contains("先清洗"))
      (
        {
          "findings": [
            { "claim": "清洗", "refs": [1] },
            { "claim": "伪造", "refs": [4] },
          ],
          "missing": "清单",
          "next": "查投产",
        } : Json)
    },
  )
  assert_true(
    result
    is {
      "review": {
        "findings": [{ "claim": "清洗", "sources": [{ "page": 1, .. }], .. }],
        ..
      },
      ..
    },
  )
}
