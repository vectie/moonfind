///|
fn selector_draft(expr : String) -> Json {
  {
    "reason": "匹配正文并排除招聘",
    "code": [
      "fn collect(rows : Array[String], terms : Array[String], links : Bool, depth : Int) -> Array[Int] {",
      "  let result : Array[Int] = []",
      "  for i, row in rows {",
      "    if links || (" + expr + ") { result.push(i) }",
      "  }",
      "  result",
      "}",
    ],
    "tests": [
      { "html": "<p>产线测试</p>", "expect": "产线" },
      { "html": "<p>招聘产线工人</p>", "expect": "" },
    ],
  }
}

///|
async test "MoonFind opens a job, repairs compile and test failures, walks real anchors and reuses by host" {
  let root = @fs.tmpdir(prefix="selector")
  defer @fs.rmdir(root, recursive=true)
  let day = "2026-12-20"
  let seed = "https://www.example.com/index"
  let home = "<html><title>Example</title><a href='/line'>介绍</a><p>AX301 module factory</p></html>"
  let cache = root + "/origins"
  let old = query_part()
  let doc = cross_document(old, seed, home).unwrap()
  ignore(read_index(cache, day, seed, "document-layout", fn() { home }))
  ignore(
    read_index(cache, day, "https://www.example.com/line", "document-layout", fn() {
      "<html><p>公司介绍</p><p>招聘产线工人</p><p>模组产线 A51</p></html>"
    }),
  )
  remember(cache + "/sources/" + book_key(old), old, day, doc)
  let q : Request = {
    kind: "站内查证",
    issuer: "",
    subject: old.subject,
    topic: "试验",
    terms: ["产线"],
  }
  let direct = research_site(root, day, { ..q, terms: ["介绍"], }, (_, _) => {
    fail("unexpected author")
  })
  assert_true(
    direct is { "strategy": "literal", "history": [], "documents": [_, _], .. },
  )
  assert_true(!@fs.exists(cache + "/moonbit"))
  let mut calls = 0
  let response = research_site(root, day, q, async fn(dir, prompt) {
    assert_true(prompt.contains("MoonFind"))
    assert_true(
      @fs.exists(dir.split_once("/try-").unwrap().0.to_owned() + "/task.json"),
    )
    calls += 1
    match calls {
      1 => selector_draft("broken(")
      2 => selector_draft("row.contains(\"产线\")")
      _ =>
        selector_draft("row.contains(\"产线\") && !row.contains(\"招聘\")")
    }
  })
  guard response
    is {
      "task": { "owner": "MoonFind", .. },
      "history": [
        { "error": String(err), .. },
        { "error": String(err2), .. },
        { "action": "修订", .. },
      ],
      "collector": {
        "language": "MoonBit",
        "revision": String(id),
        "passed": 2,
        ..
      },
      "documents": [{ "passages": [{ "text": "模组产线 A51", .. }], .. }],
      ..
    } else {
    fail(response.stringify())
  }
  assert_true(!err.is_empty() && !err2.is_empty())
  assert_eq(calls, 3)
  assert_true(
    collectors(root, "MoonBit") is [{ "revision": String(v), .. }] && v == id,
  )
  let installed = cache + "/moonbit/versions/" + id
  assert_true(@fs.exists(installed + "/main.mbt"))
  assert_eq(@fs.read_file(installed + "/policy.json").text(), "{}")
  let another = Json({
    ..q,
    topic: "不同问题",
    terms: ["模组", "产线"],
  })
  let reused = discover(root, day, another, false)
  assert_true(
    reused
    is {
      "history": [{ "action": "复用", .. }],
      "collector": { "revision": String(v), .. },
      ..
    } &&
    v == id,
  )
  assert_eq(reused, discover(root, day, another, true))
  let miss = research_site(root, day, { ..q, terms: ["光刻"], }, (_, _) => {
    fail("author unavailable")
  })
  assert_true(miss is { "documents": [], "error": String(_), .. })
  assert_eq(
    @fs.read_file(cache + "/moonbit/" + digest("www.example.com")).text(),
    id,
  )
}

///|
test "generated selectors cannot supply host imports or omit a negative case" {
  let pg : Collector = @json.from_json(selector_draft("true"))
  for code in ["extern \"wasm\"", "#alias", "@env.args()", "fn main"] {
    try reader_source({ ..pg, code: pg.code + [code], }) catch {
      _ => continue
    } noraise {
      _ => fail("unsafe program")
    }
  }
  try reader_suite([pg.tests[0]]) catch {
    _ => ()
  } noraise {
    _ => fail("missing counterexample")
  }
}

///|
test "review detects a semantic miss even when every query term is already present" {
  let packet : Json = {
    "documents": [{ "url": "A", "passages": [{ "text": "电子纸产线" }] }],
  }
  let windows = [("A", "电子纸产线"), ("B", "激光定位工位")]
  let review : Challenge = {
    classes: None,
    gap: "检查生产工位",
    keep: [0, 1],
    skip: [],
    query: None,
    rescan: None,
    expand: None,
    context: None,
  }
  assert_eq(missed_examples(packet, windows, review), ["B 激光定位工位"])
}

///|
async test "a selector that passes its new cases still has to pass its predecessor's suite" {
  let tmp = @fs.tmpdir(prefix="selector-regression")
  defer @fs.rmdir(tmp, recursive=true)
  let old : Collector = @json.from_json(selector_draft("true"))
  let next : Collector = {
    code: old.code,
    tests: [
      { html: "<p>新增</p>", expect: "新增", },
      { html: "<script>无关</script>", expect: "", },
    ],
  }
  let combined = with_regressions(next, Some(old))
  assert_eq(combined.tests.length(), 4)
  build_reader(tmp, next)
  try build_reader(tmp, combined) catch {
    _ => ()
  } noraise {
    _ => fail("Overbroad selector passed older counterexample")
  }
}
