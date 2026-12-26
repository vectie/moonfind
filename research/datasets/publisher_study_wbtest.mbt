///|
test "a diagnosis cannot overwrite the measured outcome" {
  let facts : Json = {
    "route": "发现发布机构",
    "newRows": [1],
    "newFields": [[1, "地址"]],
    "sources": [
      { "host": "alpha.example", "newFields": [[1, "地址"]] },
      { "host": "beta.example", "newFields": [] },
    ],
  }
  let card = publisher_feedback({
    "prior": { "history": [{ "outcome": facts }] },
    "lastExperiment": { "context": { "gap": "旧诊断" }, "outcome": facts },
  })
  assert_false(card.stringify().contains("旧诊断"))
  assert_true(
    card
    is {
      "measured": [{ "credited": [{ "host": "alpha.example", .. }], .. }],
      ..
    },
  )
}

///|
test "reread only credits new rows and keeps disjoint passages separate" {
  let lines = ["one", "two", "three", "four"]
  assert_eq(publication_context(lines, [3, 1], 1), [0, 1, 2, 3])
  assert_eq(publication_context(lines, [1], 0), [1])
  assert_eq(publication_windows(lines, [0, 1, 3], Set(["one"])), [
    "one two", "four",
  ])
  assert_eq(publication_windows(lines, [3, 0], Set(["one", "four"])), [])
  assert_eq(publication_windows(lines, [2, 0], Set([])), ["three", "one"])
}

///|
test "unregistered sources require a citation and a readable interface" {
  assert_eq(disclosed_hosts("网址 https://www.New.Example/a"), [
    "www.new.example",
  ])
  assert_eq(disclosed_hosts("foo@www.fake.example"), [])
  let root = "https://publisher.example/"
  let source =
    #|<html><body>
    #|<form action="/search" method="GET"><input name="words" type="search"></form>
    #|<form action="/search" method="POST"><input name="secret"></form>
    #|<form action="https://other.example/search"><input type="search" name="q"></form>
    #|<form action="/search"><input name="q"><input type="hidden" name="key" value="private"></form>
    #|<!-- <a href="/absent">skip</a> -->
    #|<script><a href="/script">skip</a></script>
    #|<a href="https://new.example/public/index.html">新发布者</a>
    #|<link type="application/json" href="data.json">
    #|<a href="manual.pdf">文档</a>
    #|</body></html>
  let links = advertised_reads(root, source, ["厂"])
  assert_eq(links.map(l => l.0), [
    root + "search?words=%e5%8e%82",
    root + "data.json",
    root + "manual.pdf",
  ])
  let new_sites = outbound_citations(root, source)
  assert_eq(new_sites.length(), 1)
  assert_eq(new_sites[0].entry, "https://new.example/public/index.html")
  assert_eq(new_sites[0].digest, digest(source))
  let choice = publisher_choices(
    { "ids": [-1, 2, 0, 0, 0.5], "url": "https://other.example/" },
    new_sites,
  )
  assert_eq(choice.map(n => n.host), ["new.example"])
}

///|
async test "a cited publisher is learned, repaired, tried on JSON and reused, then credited only by review" {
  let root = @fs.tmpdir(prefix="publication")
  defer @fs.rmdir(root, recursive=true)
  let site = "https://fab.example/"
  let html =
    #|<html><body><link rel="alternate" type="application/json" href="/supply.json"><a href="/jobs">招聘</a></body></html>
  let api : Json = {
    "items": [
      { "title": "厂区投产", "url": "/site" },
      { "title": "外部", "url": "https://other.example/wrong" },
    ],
  }
  let page = Ref("<html><body><p>示例厂区年产十万件</p></body></html>")
  let reads = []
  let fetch : async (String) -> String = url => {
    reads.push(url)
    if url == site {
      html
    } else if url == site + "supply.json" {
      api.stringify()
    } else if url == site + "site" {
      page.val
    } else {
      fail("invented URL")
    }
  }
  let q : Request = {
    kind: "批量查证",
    terms: ["厂区"],
    subject: "测试资料",
    issuer: "",
    topic: "年产",
  }
  let input : CollectionInput = { context: ["当地"], seen: [], tried: [], }
  let raw = "网址 https://fab.example/"
  let book : Volume = {
    source: {
      url: "https://filing.example/report.pdf",
      hash: digest(raw),
      code: "1",
      text: "",
      title: "年报",
      date: "",
      issuer: "甲",
      kind: "正文",
      page: 1,
    },
    pages: [raw],
  }
  let lib : Library = {
    volumes: [book],
    catalog: [],
    fingerprint: digest(raw),
    rejected: 0,
    unmapped: 0,
  }
  let calls = Ref(0)
  let author : async (String, String) -> Json = (dir, prompt) => {
    if dir.has_suffix("/institutions") {
      assert_true(prompt.contains("fab.example"))
      return {
        "action": if calls.val > 0 {
          "复用"
        } else {
          "编写"
        },
        "ids": [0],
        "terms": ["厂区"],
      }
    }
    calls.val += 1
    assert_true(prompt.contains("supply.json"))
    if calls.val == 2 {
      assert_true(prompt.contains("expect"))
    }
    {
      "code": [
        "fn collect(rows : Array[String], _terms : Array[String], links : Bool, _depth : Int) -> Array[Int] {",
        "let out : Array[Int] = []", "for i,r in rows { if (links && (r.contains(\"JSON GET\") || r.contains(\"厂区\"))) || (!links && r.contains(\"年产\")) {out.push(i)} }",
        "out", "}",
      ],
      "tests": [
        {
          "html": "<p>年产一件</p>",
          "expect": if calls.val == 1 {
            "0"
          } else {
            "年产"
          },
        },
        { "html": "<p>无关</p>", "expect": "" },
      ],
    }
  }
  for i in 0..<2 {
    let id = digest(i.to_string())
    let day = "2026-01-01"
    let packet = publisher_study(
      root,
      day,
      id,
      q,
      input,
      lib,
      Json::null(),
      author,
      fetch,
    ).unwrap()
    assert_eq(calls.val, 2)
    assert_true(
      packet
      is {
        "collector": { "verified": true, "passed": 2, .. },
        "documents": [
          {
            "channel": "发布机构原文",
            "passages": [{ "text": "示例厂区年产十万件", .. }],
            ..
          },
        ],
        ..
      },
    )
    if i == 1 {
      assert_true(packet is { "history": [{ "action": "复用", .. }], .. })
    }
    let dir = root + "/origins/collections/" + id
    put_reader(dir, "request.json", Json(q).stringify())
    let key = digest(page.val) + ":1"
    let review : Json = {
      "session": id,
      "targets": [1],
      "baseline": if i == 0 {
        Json::array([])
      } else {
        Json([(1, "产能")])
      },
      "shared": [],
      "reviewed": [[1, "产能", key, "fact"]],
    }
    let outcome = collection_outcome(root, review, false)
    if i == 0 {
      // A republished page with a different digest still repeats a field.
      page.val = "<html><body><p>示例厂区年产十万件</p><p>本期更新</p></body></html>"
      assert_true(collectors(root, "") is [{ "language": "MoonBit", .. }])
      assert_true(
        outcome
        is {
          "sources": [
            { "host": "fab.example", "newFields": [[1, "产能"]], .. },
          ],
          ..
        },
      )
    } else {
      assert_true(
        outcome is { "sources": [{ "pages": 1, "newFields": [], .. }], .. },
      )
    }
  }
  assert_eq(reads, [
    site,
    site + "supply.json",
    site + "site",
    site,
    site + "supply.json",
    site + "site",
  ])
}
