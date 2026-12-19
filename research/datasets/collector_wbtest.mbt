///|
fn plant_reader() -> Collector {
  {
    code: [
      "follow 1 介绍|about", "follow 2 车间", "skip 招聘", "emit 1 0 产线&车间|factory",
    ],
    tests: [
      {
        html: "<p>甲公司</p><p>车间有产线</p>",
        expect: "甲公司 车间",
      },
      { html: "<p>招聘工人到车间产线</p>", expect: "", },
    ],
  }
}

///|
test "reader follows actual anchors, retains numeric identifiers and ignores unrelated hosts and scripts" {
  let html = "<script><a href='/bad'>spam</a></script><a href='https://www.other.cn/'>bad</a><a href='https://www.example.cn'>CN</a><a href='/cn.aspx?cid=1'>中文</a><a href='?token=abc'>no</a>"
  let url = "https://www.example.com/vendor/"
  assert_true(reader_links(url, "<!--<a href='/skip'>no</a>-->").is_empty())
  assert_eq(reader_links(url, html), [
    ("https://www.example.cn/", "CN"),
    ("https://www.example.com/cn.aspx?cid=1", "中文"),
  ])
  assert_true(publisher_link(url, "//127.0.0.1/") is None)
  assert_true(publisher_link(url, "https://sub.example.cn/site") is None)
  assert_true(publisher_link(url, "https://www.example.cn.fake.org/") is None)
  assert_true(publisher_link(url, "/path/../admin") is None)
  assert_true(publisher_link(url, "/path?email=foo") is None)
  assert_eq(publisher_link(url, "child.htm"), Some(url + "child.htm"))
}

///|
test "invalid instructions and overbroad repairs fail tests" {
  let p = plant_reader()
  reader_tests(compile_reader(p.code), p.tests)
  for
    lines in [
      ["get /", "emit 1 1 abc"],
      ["follow 1 https://x.example/", "emit 0 0 abc"],
      ["follow 4 entry", "emit 0 0 abc"],
      ["follow 1 about", "emit 1 0 车间"],
    ] {
    try reader_tests(compile_reader(lines), p.tests) catch {
      _ => continue
    } noraise {
      _ => fail("Accepted bad collector")
    }
  }
}

///|
async test "independent reader, live holdout, regression guard, registry reuse, frozen replay" {
  let root = @fs.tmpdir(prefix="collector")
  defer @fs.rmdir(root, recursive=true)
  let day = "2026-12-20"
  let seed = "https://www.example.com/index"
  let home = "<html><title>Example</title><a href='/about'>介绍</a><p>AX301 factory</p></html>"
  let cache = root + "/origins"
  let old = query_part()
  let doc = cross_document(
    old,
    seed,
    home.replace_all(old="factory", new="module factory"),
  ).unwrap()
  for
    (url, body) in [
      (seed, home.replace_all(old="factory", new="module factory")),
      (
        "https://www.example.com/about", "<html><title>Company</title><a href='/line'>车间</a></html>",
      ),
      (
        "https://www.example.com/line", "<html><title>制造</title><p>乙厂</p><p>车间自动产线 A51</p></html>",
      ),
    ] {
    ignore(read_index(cache, day, url, "document-layout", fn() { body }))
  }
  remember(cache + "/sources/" + book_key(old), old, day, doc)
  guard doc is { "digest": String(id), .. } else { fail("Missing seed") }
  let req : Json = {
    "kind": "自编采集",
    "issuer": id,
    "subject": "Example",
    "terms": ["产线"],
    "topic": "",
  }
  guard req is Object(fields) else { fail("missing fields") }
  let sample = discover(root, day, req, false)
  assert_true(sample is { "links": [String(_)], .. })
  let program = plant_reader()
  fields["program"] = Json({
    ..program,
    code: program.code.filter(s => !s.has_prefix("follow 2")),
  })
  let failed = discover(root, day, req, false)
  assert_true(
    failed is { "collector": { "verified": false, .. }, "documents": [], .. },
  )
  assert_true(!@fs.exists(cache + "/collectors"))
  fields["program"] = Json(program)
  let result = discover(root, day, req, false)
  guard result
    is {
      "collector": { "revision": String(rev), "verified": true, .. },
      "linked": 1,
      "documents": [_, { "passages": [{ "text": String(s), .. }], .. }],
      ..
    } else {
    fail("No held-out page")
  }
  assert_true(s.contains("乙厂 车间自动产线 A51"))
  assert_eq(discover(root, day, req, true), result)
  assert_true(
    collectors(root, "车间") is [{ "revision": String(listed), .. }] &&
    listed == rev,
  )
  assert_true(collectors(root, "other") is [])
  fields["parent"] = Json(rev)
  fields["program"] = Json({
    ..program,
    code: ["follow 1 about", "emit 0 0 车间"],
  })
  try discover(root, day, req, false) catch {
    _ => ()
  } noraise {
    _ => fail("Lost regression cases")
  }
  fields.remove("parent")
  fields.remove("program")
  fields["revision"] = Json(rev)
  fields["terms"] = ["自动"]
  assert_true(discover(root, day, req, false) is { "linked": 1, .. })
  @fs.rename(
    cache + "/collectors/" + rev + ".json",
    cache + "/old.json",
    replace=false,
  )
  fields["terms"] = ["扩建"]
  fields["restore"] = Json({
    ..program,
    code: ["follow 1 about", "emit 1 0 车间"],
  })
  try discover(root, day, req, false) catch {
    _ => ()
  } noraise {
    _ => fail("Another program registered under an old key")
  }
  fields["restore"] = Json(program)
  assert_true(discover(root, day, req, false) is { "linked": 1, .. })
  fields.remove("restore")
  @fs.write_file(cache + "/collectors/" + rev + ".json", "{}")
  fields["terms"] = ["车间"]
  try discover(root, day, req, false) catch {
    _ => return
  } noraise {
    _ => fail("Changed reader")
  }
}

///|
test "the detail title nested under an image can select a link past the landing page" {
  let links = reader_links(
    "https://works.example/", "<a href='/post/1'>详情</a><a href='/post/2'>详情</a><a href='/post/2'><div><img src='x'></div><h3>车间升级</h3></a>",
  )
  let rules = compile_reader([
    "follow 1 post", "follow 4 车间", "emit 1 1 极片",
  ])
  assert_eq(
    next_link(rules[1], links, Set([])),
    Some("https://works.example/post/2"),
  )
}

///|
test "repair samples prefer a new partial match over recurring navigation" {
  let shared = "重复的企业简介出现在各个页面，一直重复。"
  let sample = reader_sample(
    [
      shared, "这里公开了技术资料和其他说明。", "在三号车间利用自动探针台。",
    ],
    ["自动化车间"],
    Set([shared]),
  )
  assert_true(sample[0].contains("三号车间"))
}
