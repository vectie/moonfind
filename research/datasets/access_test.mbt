///|
fn sample() -> @datasets.Dataset {
  let a : @datasets.Row = {
    id: "one",
    kind: "notice",
    source_id: "T1",
    title: "服务",
    published_on: "2026-02-01",
    url: "https://example.org/list/1",
    excerpt: "测试",
    sha256: "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
  }
  {
    contract: "moonfind.dataset.v1",
    name: "fixture",
    scope: "test",
    as_of: "2026-02-28",
    feeds: [
      {
        name: "notices",
        kind: "notice",
        revision: "v1",
        prefix: "https://example.org/list/",
      },
    ],
    records: [
      {
        ..a,
        id: "two",
        title: "测试",
        url: "https://example.org/list/2",
        excerpt: "服务",
      },
      a,
    ],
  }
}

///|
async test "multiple consumers reopen one version and detect replacement" {
  let dir = @fs.tmpdir(prefix="dataset")
  defer @fs.rmdir(dir, recursive=true)
  let d = sample()
  let version = d.publish(dir)
  assert_eq(d.publish(dir), version)
  let another = { ..d, as_of: "2026-03-01", }
  assert_true(another.publish(dir) != version)
  assert_eq(@datasets.inventory(dir).length(), 2)
  let data = @datasets.load(dir, version)
  assert_eq(data.lookup("one").source_id, "T1")
  assert_true(
    data.search("notices", "服务 服务", 1)
    is { "matches": [{ "id": "one", .. }], "total": 2, .. },
  )
  assert_true(data.search("*", "未知", 1) is { "matches": [], .. })
  @fs.write_file(
    dir + "/" + version + ".json",
    ToJson::to_json(another).stringify(),
  )
  try @datasets.load(dir, version) catch {
    _ => ()
  } noraise {
    _ => fail("Substitution")
  }
}

///|
test "fail closed on invalid interfaces, chronology and record identities" {
  let d = sample()
  let a = d.records[0]
  for
    r in [
      { ..a, published_on: "2026-02-29", },
      { ..a, published_on: "2026-03-01", },
      { ..a, url: "https://example.org/list/../x", },
      { ..a, url: "https://other.example/list/x", },
      { ..a, sha256: "x", },
      { ..a, kind: "outside", },
    ] {
    try ({ ..d, records: [r], } : @datasets.Dataset).version() catch {
      _ => continue
    } noraise {
      _ => fail("Invalid row")
    }
  }
  for
    bad in [
      { ..d, records: [a, a], },
      { ..d, feeds: [d.feeds[0], d.feeds[0]], },
    ] {
    try bad.version() catch {
      _ => continue
    } noraise {
      _ => fail("Duplicate identity")
    }
  }
  try d.search("arbitrary", "测试", 1) catch {
    _ => ()
  } noraise {
    _ => fail("Unknown feed")
  }
}

///|
test "track new records separately from changed text and missing listings" {
  let first = sample()
  let next = {
    ..first,
    records: [
      { ..first.records[0], excerpt: "changed", },
      { ..first.records[1], id: "three", },
    ],
  }
  assert_true(
    next.changes(first)
    is {
      "added": ["three"],
      "changed": ["two"],
      "missing_from_sample": ["one"],
      ..
    },
  )
  let other = { ..next, feeds: [{ ..first.feeds[0], revision: "v2", }], }
  try next.changes(other) catch {
    _ => ()
  } noraise {
    _ => fail("Mixed interface versions")
  }
}

///|
async test "approved path captured once, frozen misses and traversal do not invoke transport" {
  let d = sample()
  let feed = d.feeds[0]
  let root = @fs.tmpdir(prefix="feed")
  defer @fs.rmdir(root, recursive=true)
  let calls = []
  fn fetch(s : String) -> String {
    calls.push(s)
    "example"
  }
  let url = d.records[0].url
  assert_eq(feed.capture(root, url, false, s => fetch(s)), "example")
  assert_eq(feed.capture(root, url, true, s => fetch(s)), "example")
  for
    (bad, frozen) in [
      (url + "2", true),
      (url + "/../x", false),
      (url + "%2e", false),
      (url + "?q=1", false),
    ] {
    try feed.capture(root, bad, frozen, s => fetch(s)) catch {
      _ => continue
    } noraise {
      _ => fail("Unexpected fetch")
    }
  }
  assert_eq(calls.length(), 1)
  assert_eq(feed.capture(root, feed.prefix, false, s => fetch(s)), "example")
  assert_eq(calls.length(), 2)
}
