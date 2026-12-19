///|
async test "new materials replay offline without filling a missing snapshot" {
  let root = @fs.tmpdir(prefix="offline-sources")
  defer @fs.rmdir(root, recursive=true)
  for
    kind in [
      "站内查证", "产品目录", "客户认证", "环评", "招投标", "专利",
      "论文",
    ] {
    let q : Json = {
      "kind": kind,
      "issuer": "688001",
      "subject": "测试公司",
      "topic": "设备",
      "terms": ["设备"],
    }
    try @datasets.discover(root, "2026-12-19", q, true) catch {
      _ => continue
    } noraise {
      _ => fail("Missing source returned a result")
    }
  }
  assert_true(@datasets.origins(root, "") is [])
}

///|
async test "a new collector registry is empty and never calls a publisher" {
  let root = @fs.tmpdir(prefix="fresh-collectors")
  defer @fs.rmdir(root, recursive=true)
  assert_true(@datasets.collectors(root, "") is [])
}
