///|
fn study_fixture(text : String) -> Material {
  {
    kind: "网页",
    url: "https://example.org/doc",
    title: "记录",
    issuer: "示例",
    code: "",
    date: "",
    hash: digest(text),
    page: 0,
    text,
  }
}

///|
test "index relay only accepts requested searches and deduplicates upgraded links without accepting snippets" {
  let list = []
  relay_sources(
    {
      "provider": "搜索",
      "results": [
        {
          "query": "甲",
          "links": [
            {
              "url": "http://example.org/doc#anchor",
              "title": "索引",
              "text": "已投产",
            },
            { "url": "https://example.org/doc", "title": "重复" },
            { "url": "javascript:void(0)", "title": "拒绝" },
          ],
        },
        {
          "query": "乙",
          "links": [{ "url": "https://example.org/skip", "title": "无关" }],
        },
      ],
    },
    ["甲"],
    list,
  )
  assert_eq(list.length(), 1)
  assert_eq(list[0].title, "索引")
  assert_eq(list[0].url, "https://example.org/doc")
  let goal = study_goal(
    {
      "plan": { "subject": "主体", "project": "项目", "url": "藏起" },
      "table": { "rows": ["不提供答案"] },
      "status": { "next": "还缺什么" },
    },
    "",
  )
  assert_eq(goal, "主体 项目 还缺什么")
}

///|
test "keep literal multi-line records, refuse invented text, partial numeric tokens and cross-row quantities" {
  let pages = [
    study_fixture("机器 TX-8 21 +12\n待确认\n预热工件\n冷却定型"),
  ]
  let rows : Array[Json] = [
    {
      "doc": "0",
      "start": "0",
      "end": 0,
      "kind": "设备计划",
      "field": "机器 TX-8",
      "value": "12",
      "group": "",
    },
    {
      "doc": 0,
      "start": 0,
      "end": 0,
      "kind": "设备计划",
      "field": "机器",
      "value": "2",
      "group": "",
    },
    {
      "doc": 0,
      "start": 0,
      "end": 1,
      "kind": "设备实装",
      "field": "机器",
      "value": "21",
      "group": "",
    },
    {
      "doc": 0,
      "start": 2,
      "end": 3,
      "kind": "设计工序",
      "field": "预热",
      "value": "预热工件冷却定型",
      "group": "",
    },
    {
      "doc": 0,
      "start": 1,
      "end": 2,
      "kind": "现场工序",
      "field": "预热",
      "value": "完成",
      "group": "",
    },
  ]
  let results = grounded_reading(rows, pages)
  assert_eq(results.length(), 2)
  assert_true(results[0] is { "kind": "设备计划", .. })
  assert_true(
    results[1] is { "source": { "text": "预热工件\n冷却定型", .. }, .. },
  )
  assert_eq(
    valid_marks(pages, [
      (0, 1, "确认"),
      (0, 1, "缺少"),
      (0, 1, "确认"),
      (1, 5, "确认"),
    ]).length(),
    1,
  )
  try
    verify_spans(["预热工件"], [(0, 0, "步骤", "工件", "冷却")])
  catch {
    _ => ()
  } noraise {
    _ => fail("Invented field")
  }
}

///|
test "link records only for the same project and preserve name and quantity conflicts" {
  let plan : StudyPlan = {
    subject: "甲",
    project: "二期",
    company: "乙",
    code: "600000",
    queries: [],
    terms: [],
    hosts: [],
    gap: "",
  }
  let prior : Json = {
    "plan": { "project": "二期" },
    "table": {
      "source": {},
      "rows": [
        { "name": "样机 D-1", "count": 1, "section": "甲", "page": 1 },
        { "name": "配件 D-2", "count": 12, "section": "乙", "page": 2 },
        { "name": "备用 D-3", "count": 5, "section": "乙", "page": 3 },
      ],
    },
  }
  let review : Json = {
    "observations": [
      { "kind": "设备计划", "field": "样机 D-1", "value": "+2" },
      { "kind": "设备计划", "field": "机床 D-2", "value": "+12" },
    ],
  }
  assert_true(
    compare_readings(prior, plan, review)
    is {
      "quantities": 1,
      "names": 1,
      "unresolved": 1,
      "items": [{ "actual": [], .. }, ..],
      ..
    },
  )
  assert_true(
    compare_readings(prior, { ..plan, project: "一期", }, review) is Null,
  )
}

///|
async test "diagnose a held-out prose miss, compose executable MoonBit, learn another format, and reuse offline" {
  let dir = @fs.tmpdir(prefix="study-test")
  defer @fs.rmdir(dir, recursive=true)
  let pages = [study_fixture("在库甲\n备忘"), study_fixture("出库乙")]
  let audit : ReadingAudit = {
    diagnosis: "分辨物流事件",
    family: "记录",
    examples: [0],
    keep: [(0, 0, "在库"), (1, 0, "出库")],
    exclude: [(0, 1, "备忘")],
  }
  let extra = [study_fixture("退件丙")]
  let observed : Json = {
    "observations": [
      {
        "kind": "变更",
        "field": "退件",
        "value": "退件丙",
        "doc": 0,
        "start": 0,
        "end": 0,
      },
    ],
  }
  let mut calls = 0
  let author = async fn(_dir : String, prompt : String) -> Json {
    put_reader(_dir, "prompt.txt", prompt)
    assert_false(prompt.contains("出库乙"))
    calls += 1
    let key = if calls == 1 {
      "在库"
    } else if calls == 2 {
      "出库"
    } else {
      "退件"
    }
    let name = if calls == 1 { "read" } else { "extra" }
    {
      "code": [
        "fn " +
        name +
        "(lines : Array[String]) -> Array[(Int,Int,String,String,String)] {",
        "  [for n,s in lines if s.contains(\"" +
        key +
        "\") => (n,n,\"事件\",\"" +
        key +
        "\",s)]",
        "}",
      ],
      "tests": [
        [[key + "正例"], key],
        [[if calls == 2 { "在库甲" } else { "无关" }], ""],
      ],
    }
  }
  let result = teach_reading(
    dir + "/base",
    dir + "/job",
    pages,
    audit,
    author,
    extra~,
    observed~,
  )
  assert_eq(calls, 3)
  assert_true(
    result
    is {
      "history": [
        { "held": 0, "improved": false, .. },
        { "held": 1, "improved": true, .. },
        { "exact": 1, "improved": true, .. },
      ],
      "transfer": { "exactFields": [0], .. },
      ..
    },
  )
  let again = teach_reading(
    dir + "/base",
    dir + "/job",
    pages,
    audit,
    author,
    extra~,
    observed~,
  )
  assert_eq(calls, 3)
  assert_true(
    again is { "selected": { "tests": Array(a), .. }, .. } && a.length() == 5,
  )
}

///|
async test "a new study resumes yesterday's question, refuses damaged reports, and does not feed today's answer back" {
  let dir = @fs.tmpdir(prefix="study-history")
  defer @fs.rmdir(dir, recursive=true)
  for day in ["2025-01-10", "2025-01-11", "2025-01-12"] {
    let raw = ({ "model": "X03", "observed": { "next": day } } : Json).stringify()
    put_reader(dir, day + ".json", raw)
    put_reader(
      dir,
      day + ".json.sha256",
      if day == "2025-01-11" {
        digest("other")
      } else {
        digest(raw)
      },
    )
  }
  assert_true(
    study_prior(dir, "X03", "2025-01-12", previous=true)
    is { "observed": { "next": "2025-01-10", .. }, .. },
  )
  assert_true(study_prior(dir, "X02", "2025-01-12", previous=true) is Null)
}

///|
async test "multi-line self-tests accept both line boundaries and spaces" {
  let tmp = @fs.tmpdir(prefix="study-lines")
  defer @fs.rmdir(tmp, recursive=true)
  let code = [
    "fn read(lines : Array[String]) -> Array[(Int,Int,String,String,String)] { if lines.length()==2 { [(0,1,\"过程\",lines[0],lines[1])] } else { [] } }",
  ]
  compile_reading(tmp, {
    code,
    tests: [
      (["操作", "结束"], "操作\n结束"),
      (["操作", "结束"], "操作 结束"),
      (["无关"], ""),
    ],
  })
}

///|
async test "literal procurement text alone cannot count as an installation when the second reader disagrees" {
  let dir = @fs.tmpdir(prefix="challenge")
  defer @fs.rmdir(dir, recursive=true)
  let pages = [study_fixture("计划安装 样机 12 台")]
  let plan : StudyPlan = {
    subject: "甲",
    project: "二期",
    company: "乙",
    code: "600000",
    queries: [],
    terms: [],
    hosts: [],
    gap: "",
  }
  let result = observe_documents(dir, plan, pages, async fn(path, prompt) {
    put_reader(path, "prompt", prompt)
    if path.has_suffix("verify") {
      return { "verified": [] }
    }
    {
      "observations": [
        {
          "doc": 0,
          "start": 0,
          "end": 0,
          "kind": "设备实装",
          "field": "样机",
          "value": "12",
          "group": "",
        },
      ],
      "gap": "缺",
      "next": "查证",
    }
  })
  assert_true(result is { "observations": [], "rejected": 1, .. })
}

///|
async test "resume only complete MoonClaw drafts for this diagnosis" {
  let dir = @fs.tmpdir(prefix="prior-reader")
  defer @fs.rmdir(dir, recursive=true)
  let prompt = "检查断句"
  let action = "collector-" + digest(prompt)[:20].to_owned()
  let input = (
    { "model": "local", "prompt": prompt, "action_id": action } : Json).stringify()
  let id = digest(input)
  let path = dir + "/extension-1/" + id
  put_reader(path, "request.json", input)
  assert_true(previous_extensions(dir, "断句").is_empty())
  let content = ({ "code": ["fn extra("], "tests": [] } : Json).stringify()
  let output = (
    { "model": "local", "action_id": action, "request": id, "text": content } :
    Json).stringify()
  put_reader(path + "/turns", id + ".json", output)
  assert_eq(previous_extensions(dir, "断句").length(), 1)
  assert_true(previous_extensions(dir, "其他").is_empty())
  put_reader(path, "request.json", input + " ")
  assert_true(previous_extensions(dir, "断句").is_empty())
}
