///|
fn spare_driver() -> HostDriver {
  let code =
    #|fn drive(stage : String, rows : Array[String], words : Array[String], state : Array[Int]) -> Array[Int] {
    #|  if stage=="search" {
    #|    for i,s in rows {
    #|      if state[i]==-1 && !words.contains(s) { return [i] }
    #|    }
    #|    return []
    #|  }
    #|  explore(stage,rows,words).map(p=>p.0)
    #|}
  {
    code: [code],
    tests: [
      (["A", "B"], ["A"], [-1, -1], [1]),
      (["A", "B"], ["A"], [-1, 1], []),
    ],
  }
}

///|
test "host scoring subtracts lost fields and excludes common evidence, prior knowledge, other lanes and leads" {
  let current = shipped_driver()
  let pg = spare_driver()
  let trial : Json = {
    "planned": true,
    "executed": true,
    "current": current,
    "parent": driver_id(current),
    "engine": "frozen",
    "candidate": { "revision": driver_id(pg), "program": pg },
    "controlPages": ["a", "both"],
    "trialPages": ["b", "both", "peer"],
  }
  let packet : Json = {
    "inspection": {
      "session": "review",
      "route": "改进研究方法",
      "method": { "revision": "frozen" },
      "coverage": [0],
      "pages": ["a", "b", "both", "peer"],
      "host": trial,
    },
  }
  let review : CollectionReview = {
    session: "review",
    targets: [1],
    baseline: [(1, "old")],
    shared: ["peer"],
    reviewed: [
      (1, "old", "b", "fact"),
      (1, "peer", "peer", "fact"),
      (-1, "site", "b", "candidate"),
      (1, "dispute", "b", "dispute"),
      (1, "same", "both", "fact"),
      (1, "common", "b", "fact"),
      (1, "common", "a", "fact"),
      (1, "gain", "b", "fact"),
      (1, "cost", "a", "fact"),
    ],
  }
  assert_true(
    knowledge_gain(packet, review)
    is {
      "host": {
        "added": [[1, "gain"]],
        "lost": [[1, "cost"]],
        "decision": "撤销修改",
        ..
      },
      ..
    },
  )
  review.reviewed.push((1, "more", "b", "fact"))
  assert_true(
    knowledge_gain(packet, review)
    is { "host": { "decision": "保留修改", "active": String(id), .. }, .. } &&
    id == driver_id(pg),
  )
}

///|
async test "MoonClaw repairs isolated host code, only a blind field gain activates it, and no-gain restores the incumbent" {
  let root = @fs.tmpdir(prefix="host-pair")
  defer @fs.rmdir(root, recursive=true)
  let engine : ResearchMethod = {
    code: [
      (
        #|fn explore(stage : String, rows : Array[String], _words : Array[String]) -> Array[(Int,String)] {
        #|  if stage=="source" {return [(0,"甲项目")]}
        #|  if stage=="interface" {return if rows[0]=="/ok" {[(0,"/ok")]} else {[]}}
        #|  [for i,_ in rows => (i,"")]
        #|}
      ),
    ],
    tests: [
      ("source", ["甲"], [], "甲项目"),
      ("interface", ["/ok"], [], "/ok"),
      ("interface", ["none"], [], ""),
    ],
  }
  let q : Request = {
    subject: "样本工程",
    kind: "批量查证",
    terms: ["乙厂"],
    topic: "厂址",
    issuer: "",
  }
  let input : CollectionInput = { tried: [], seen: [], context: ["乙城"], }
  let lib : Library = {
    volumes: [],
    catalog: [],
    rejected: 0,
    unmapped: 0,
    fingerprint: digest("lib"),
  }
  let key = digest(q.subject)
  let base = root + "/origins/methods"
  let id = digest(Json(engine).stringify())
  put_reader(base + "/versions", id + ".json", Json(engine).stringify())
  put_reader(base + "/reviewed", key, id)
  let host = root + "/origins/hosts"
  let pg = spare_driver()
  let calls = Ref(0)
  let jobs = []
  let search : async (String, Array[Json]) -> Array[Material] = (term, log) => {
    jobs.push(term)
    log.push({ "query": term, "rows": 1 })
    [
      {
        kind: "API",
        url: "https://report.example/" + term,
        title: term,
        issuer: term,
        code: "0",
        text: term,
        date: "",
        hash: digest(term),
        page: 0,
      },
    ]
  }
  let fetch : async (Array[Material], Array[String]) -> Array[Volume] = (
    files,
    _,
  ) => {
    files.map(m => Volume::{
      source: { ..m, kind: "正文", },
      pages: [m.title + "建设了乙厂"],
    })
  }
  let author : async (String, String) -> Json = (dir, prompt) => {
    if dir.has_suffix("/host-plan") {
      return {
        "action": "修改宿主",
        "gap": "未覆盖任务",
        "change": "调度",
        "goal": "补证",
        "probes": [],
      }
    }
    assert_true(dir.has_suffix("/host-code"))
    calls.val += 1
    if calls.val == 1 {
      return { "code": ["fn drive() {}"], "tests": [] }
    }
    if calls.val == 2 {
      assert_true(prompt.contains("调度测试"))
      return Json(pg)
    }
    let old = shipped_driver()
    Json(HostDriver::{
      ..old,
      tests: [
        (["A", "B"], ["A"], [-1, -1], [0]),
        (["A", "B"], ["A"], [1, -1], []),
      ],
    })
  }
  let mut state : Json = { "hostTrials": true }
  for i in 0..<2 {
    let session = digest(i.to_string())
    let dir = root + "/origins/collections/" + session
    put_reader(dir, "request.json", Json(q).stringify())
    let result = method_experiment(
      root,
      "2026-01-01",
      session,
      q,
      input,
      lib,
      state,
      author,
      _ => fail("unexpected web"),
      search,
      fetch,
    ).unwrap()
    assert_true(
      result
      is {
        "inspection": { "host": { "executed": true, .. }, "pages": [_, _], .. },
        ..
      },
    )
    assert_true(
      driver_current(host, key) == (if i == 0 { shipped_driver() } else { pg }),
    )
    let review : Json = {
      "session": session,
      "targets": [1],
      "baseline": [],
      "shared": [],
      "reviewed": [[1, "地址", digest("乙厂") + ":1", "fact"]],
    }
    let gain = collection_outcome(root, review, false)
    if i == 0 {
      assert_true(gain is { "host": { "decision": "保留修改", .. }, .. })
    } else {
      assert_true(
        gain
        is {
          "host": { "decision": "撤销修改", "lost": [[1, "地址"]], .. },
          ..
        },
      )
    }
    assert_true(driver_current(host, key) == pg)
    assert_eq(collection_outcome(root, review, true), gain)
    assert_eq(collection_outcome(root, review, false), gain)
    state = { "hostTrials": true, "lastExperiment": last_experiment(root, q) }
  }
  assert_eq(calls.val, 3)
  assert_eq(jobs, ["甲项目", "乙厂", "乙厂", "甲项目"])
  assert_true(
    collectors(root, driver_id(pg)) is [{ "kind": "研究宿主", .. }],
  )
}

///|
async test "the broker rejects invalid dispatch, stale controls and changed host files" {
  let root = @fs.tmpdir(prefix="driver-failure")
  defer @fs.rmdir(root, recursive=true)
  let base = root + "/origins/hosts"
  let parent = shipped_driver()
  let pg = spare_driver()
  let id = driver_id(pg)
  let key = digest("sample")
  let session = digest("pass")
  let trial : Json = { "executed": true, "candidate": { "program": pg } }
  let verdict : Json = { "parent": driver_id(parent), "active": id }
  put_reader(base + "/versions", id + ".json", Json(parent).stringify())
  let attempt : async (Json) -> Bool = v => {
    driver_apply(root, key, session, trial, v) catch {
      _ => return false
    }
    true
  }
  assert_false(attempt(verdict))
  assert_true(driver_current(base, key) == parent)
  put_reader(base + "/versions", id + ".json", Json(pg).stringify())
  assert_false(attempt({ "parent": digest("stale"), "active": id }))
  assert_true(attempt(verdict))
  assert_true(driver_current(base, key) == pg)
  assert_false(
    attempt({ "parent": driver_id(parent), "active": driver_id(parent) }),
  )
  assert_true(driver_current(base, key) == pg)
  let engine : ResearchMethod = {
    code: [
      "fn explore(stage : String, _rows : Array[String], _words : Array[String]) -> Array[(Int,String)] { if stage==\"source\" {[(0,\"X\")]} else if stage==\"interface\" {[(0,\"/a\")]} else {[]} }",
    ],
    tests: [
      ("source", ["x"], [], "X"),
      ("interface", ["/a"], [], "/a"),
      ("text", ["other"], [], ""),
    ],
  }
  let invalid = {
    ..pg,
    code: [
      "fn drive(_stage : String, _rows : Array[String], _words : Array[String], _state : Array[Int]) -> Array[Int] { [1,1] }",
    ],
  }
  let error = try {
    driver_build(root + "/bad", engine, invalid)
    ""
  } catch {
    e => e.to_string()
  }
  assert_true(error.contains("重复"))
}

///|
async test "an incomplete program reply changes the development process and still has to pass a rebuild" {
  let dir = @fs.tmpdir(prefix="host-split")
  defer @fs.rmdir(dir, recursive=true)
  let study : DriverStudy = {
    base: dir + "/hosts",
    current: shipped_driver(),
    plan: { "goal": "实验" },
    revise: true,
    prior: Json::null(),
  }
  let engine : ResearchMethod = {
    code: [
      "fn explore(stage : String, _rows : Array[String], _words : Array[String]) -> Array[(Int,String)] { if stage==\"source\" {[(0,\"X\")]} else if stage==\"interface\" {[(0,\"/a\")]} else {[]} }",
    ],
    tests: [
      ("source", ["x"], [], "X"),
      ("interface", ["/a"], [], "/a"),
      ("text", ["other"], [], ""),
    ],
  }
  let jobs = []
  let expected = spare_driver()
  let history = []
  let found = driver_candidate(
    dir + "/build",
    dir,
    study,
    engine,
    ["A", "B"],
    history,
    (path, prompt) => {
      jobs.push(path)
      if path.has_suffix("/host-code") {
        fail("Unexpected end of file")
      }
      if path.has_suffix("/host-source") {
        return { "code": expected.code }
      }
      assert_true(
        path.has_suffix("/host-tests") && prompt.contains("fn drive("),
      )
      { "tests": expected.tests }
    },
  )
  assert_eq(jobs, [
    dir + "/host-code",
    dir + "/host-source",
    dir + "/host-tests",
  ])
  assert_true(found == Some(expected))
  assert_true(history is [{ "accepted": false, .. }, { "accepted": true, .. }])
  assert_false(@fs.exists(dir + "/hosts/reviewed"))
  let prior = driver_lesson(dir, {
    "lastExperiment": {
      "session": digest("trial"),
      "host": {
        "experiment": {
          "executed": true,
          "candidate": Json(expected),
          "control": { "jobs": ["A"] },
          "trial": { "jobs": ["A"] },
          "controlPages": ["P"],
          "trialPages": ["P"],
        },
        "verdict": { "decision": "撤销修改" },
      },
    },
  })
  assert_true(prior is { "sameQueriesAndPages": true, .. })
  let revised = []
  let next = driver_candidate(
    dir + "/new",
    dir,
    { ..study, prior, },
    engine,
    ["A", "B"],
    revised,
    (path, prompt) => {
      if path.has_suffix("/host-comparison") {
        return { "cause": "两组相同", "repair": "换一种派发次序" }
      }
      if path.has_suffix("/host-source") {
        assert_true(prompt.contains("换一种派发次序"))
        return { "code": expected.code }
      }
      assert_true(path.has_suffix("/host-tests"))
      { "tests": expected.tests }
    },
  )
  assert_true(next == Some(expected))
  assert_true(
    revised
    is [{ "action": "宿主对照复盘", .. }, { "accepted": true, .. }],
  )
  assert_false(@fs.exists(dir + "/hosts/reviewed"))
}
