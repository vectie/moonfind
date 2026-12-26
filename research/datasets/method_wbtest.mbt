///|
test "only consecutive completed zero-field reviews call for a new method" {
  let evidence = method_measurement({
    "lastExperiment": {
      "context": { "gap": "旧假设" },
      "method": {
        "attempts": [{ "error": "过期错误" }, { "accepted": true }],
        "results": [{ "opened": 2 }],
      },
    },
  })
  assert_false(evidence.stringify().contains("过期错误"))
  assert_true(
    evidence
    is {
      "execution": {
        "latest": { "accepted": true, .. },
        "observations": [{ "opened": 2, .. }],
        ..
      },
      ..
    },
  )
  let empty : Json = { "outcome": { "newFields": [], "candidatePages": 4 } }
  let hit : Json = { "outcome": { "newFields": [[1, "字段"]] } }
  assert_eq(
    method_streak({ "prior": { "history": [empty, empty, hit, empty] } }),
    2,
  )
  assert_eq(method_streak({ "prior": { "history": [empty, {}, empty] } }), 1)
  assert_eq(
    method_streak({
      "lastExperiment": { "zeroStreak": 0 },
      "prior": { "history": [empty, empty] },
    }),
    0,
  )
  let page = publication("https://probe.example/", "<html></html>", [])
  assert_eq(
    method_link(page, "<div data-api=\"/records.json\">", "/records.json"),
    Some("https://probe.example/records.json"),
  )
  assert_eq(
    method_link(page, "<div data-api=\"/records.json\">", "/records"),
    None,
  )
  assert_eq(
    method_link(page, "<div data-api=\"/data?token=a\">", "/data?token=a"),
    None,
  )
  assert_eq(
    method_link(
      page, "<div data-api=\"https://127.0.0.1/\">", "https://127.0.0.1/",
    ),
    None,
  )
  assert_eq(
    method_terms(["测试", "旧词", "测试", "https://new.example/"], [
      "旧词",
    ]),
    ["测试"],
  )
}

///|
async test "stalled review changes upstream discovery, decodes new fields and reuses only after independent gain" {
  let root = @fs.tmpdir(prefix="research-method")
  defer @fs.rmdir(root, recursive=true)
  let q : Request = {
    kind: "批量查证",
    terms: ["甲厂"],
    topic: "产量",
    subject: "示例行业",
    issuer: "",
  }
  let input : CollectionInput = {
    context: ["甲城"],
    seen: [],
    tried: ["旧词"],
  }
  let raw = "网址 https://first.example/"
  let book : Volume = {
    source: {
      url: "https://report.example/start.pdf",
      hash: digest(raw),
      title: "原件",
      issuer: "创始公司",
      code: "0",
      kind: "正文",
      text: "",
      date: "",
      page: 1,
    },
    pages: [raw],
  }
  let lib : Library = {
    volumes: [book],
    catalog: [],
    rejected: 0,
    unmapped: 0,
    fingerprint: digest(raw),
  }
  let reads = []
  let html = "<html><div data-daily=\"https://another.example/public.json\">数据</div><script>bad</script></html>"
  let payload = "{\"edition\":\"/verified.html\"}"
  let page = "<html><p>甲厂年产100万件</p></html>"
  ignore(
    read_index(
      root + "/origins",
      "2026-01-01",
      "https://first.example/",
      "published",
      () => html,
    ),
  )
  let fetch : async (String) -> String = url => {
    reads.push(url)
    match url {
      "https://first.example/" => html
      "https://another.example/public.json" => payload
      "https://another.example/verified.html" => page
      _ => fail("unexpected request")
    }
  }
  let queries = []
  let search : async (String, Array[Json]) -> Array[Material] = (term, _traces) => {
    queries.push(term)
    [
      {
        ..book.source,
        kind: "API",
        url: "https://report.example/next.pdf",
        issuer: "新主体",
        text: "摘要不能作证",
      },
    ]
  }
  let download : async (Array[Material], Array[String]) -> Array[Volume] = (
    items,
    _errors,
  ) => {
    let body = "甲厂今年年产50万件"
    [
      {
        source: { ..items[0], kind: "正文", hash: digest(body), },
        pages: [body],
      },
    ]
  }
  let calls = Ref(0)
  let author : async (String, String) -> Json = (path, prompt) => {
    if path.has_suffix("/method-plan") {
      return {
        "gap": "索引覆盖不足",
        "goal": "找到原件",
        "change": "据公开字段定位明细",
        "ids": [0],
        "action": if calls.val > 0 {
          "复用"
        } else {
          "编写"
        },
      }
    }
    calls.val += 1
    if calls.val == 1 {
      return { "code": [], "tests": [] }
    }
    assert_true(prompt.contains("需纯 MoonBit"))
    assert_true(prompt.contains("data-daily"))
    let code =
      #|fn explore(stage : String, rows : Array[String], words : Array[String]) -> Array[(Int,String)] {
      #|  let out : Array[(Int,String)] = []
      #|  for i,s in rows {
      #|    if stage == "source" && s.contains("厂") { out.push((i,s.split(" ").to_array()[0].to_owned()+"工程")) }
      #|    if stage == "interface" && (s.contains("daily") || s.contains("edition")) {
      #|      let a=s.split("\"").to_array()
      #|      if a.length()>=3 {out.push((i,a[a.length()-2].to_owned()))}
      #|    }
      #|    if stage == "index" || (stage=="text" && s.contains("年产")) {out.push((i,s))}
      #|  }
      #|  out
      #|}
    {
      "code": [code],
      "tests": [
        ["source", ["星厂 本地"], [], "星厂工程"],
        ["interface", ["<div data-daily=\"/today\">"], [], "/today"],
        ["interface", ["导航"], [], ""],
      ],
    }
  }
  let zero : Json = { "outcome": { "newFields": [] } }
  let mut state : Json = { "prior": { "history": [zero] } }
  let run : async (String, Json) -> Json? = (id, review) => {
    method_experiment(
      root, "2026-01-01", id, q, input, lib, review, author, fetch, search, download,
    )
  }
  assert_true(run(digest("no"), state) is None)
  state = { "prior": { "history": [zero, zero] } }
  let pointer = root + "/origins/methods/reviewed/" + digest(q.subject)
  for i in 0..<2 {
    let id = digest(i.to_string())
    let dir = root + "/origins/collections/" + id
    put_reader(dir, "request.json", Json(q).stringify())
    let packet = run(id, state).unwrap()
    assert_eq(calls.val, 2)
    assert_true(
      packet
      is {
        "inspection": { "method": { "verified": true, .. }, .. },
        "documents": [
          { "issuer": "another.example", .. },
          { "issuer": "新主体", .. },
        ],
        ..
      },
    )
    if i == 0 {
      assert_false(@fs.exists(pointer))
      assert_true(
        packet
        is {
          "history": [{ "accepted": false, .. }, { "accepted": true, .. }],
          ..
        },
      )
    } else {
      assert_true(
        packet is { "history": [{ "action": "复用方法", .. }], .. },
      )
    }
    let review : Json = {
      "session": id,
      "targets": [1],
      "baseline": if i == 0 {
        Json::array([])
      } else {
        Json([(1, "产量")])
      },
      "shared": [],
      "reviewed": [[1, "产量", digest(page) + ":1", "fact"]],
    }
    let outcome = collection_outcome(root, review, false)
    assert_true(@fs.exists(pointer))
    let version = @fs.read_file(pointer).text()
    assert_true(
      collectors(root, version)
      is [{ "kind": "研究方法", "revision": String(v), .. }] &&
      v == version,
    )
    assert_eq(collection_outcome(root, review, false), outcome)
    state = { "lastExperiment": last_experiment(root, q) }
    assert_eq(method_streak(state), i)
  }
  assert_eq(queries, ["甲厂工程", "甲厂工程"])
  assert_eq(reads.length(), 6)
  // Text repeated by a program can exceed the stdout cap in UTF-8. Only
  // send offsets across the process boundary, including batched offsets.
  let tmp = @fs.tmpdir(prefix="method-replay")
  defer @fs.rmdir(tmp, recursive=true)
  let prior = method_version(
    root + "/origins/methods",
    @fs.read_file(pointer).text(),
  ).unwrap()
  let evidence = Array::make(84, Array::make(160, "年产").join(""))
  let history = []
  let attempt = method_draft(
    tmp,
    root,
    Json::null(),
    Some(prior),
    Some(prior),
    false,
    ["复查厂"],
    [],
    [],
    history,
    (_, _) => Json::null(),
  )
  assert_true(attempt is Some((_, _, "回退试验")))
  let hits = method_run(tmp, "text", evidence, [])
  assert_eq(hits.length(), 84)
  assert_eq(hits[83], (83, ""))
  let catalog = publisher_catalog(root, "2026-01-02", lib.volumes)
  assert_true(
    catalog.any(c => {
      c.host == "another.example" &&
      c.via == "https://first.example/" &&
      c.digest == digest(html)
    }),
  )
  let wrong = root +
    "/origins/pages/" +
    digest(
      "https://first.example/2026-01-01/" +
      digest("https://first.example/ published"),
    )
  @fs.write_file(wrong, "changed")
  assert_false(
    publisher_catalog(root, "2026-01-02", lib.volumes).any(c => {
      c.host == "another.example"
    }),
  )
}
