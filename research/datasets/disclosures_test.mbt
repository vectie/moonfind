///|
async test "disclosure reads can never leave a frozen cache" {
  let root = @fs.tmpdir(prefix="filings")
  defer @fs.rmdir(root, recursive=true)
  let queries : Array[Json] = [
    { "issuer": "688001", "form": "年度报告", "terms": ["供应商"] },
    { "issuer": "", "form": "电子特气", "terms": ["供气"] },
  ]
  for q in queries {
    try @datasets.disclosures(root, "2026-12-19", q, true) catch {
      _ => continue
    } noraise {
      _ => fail("Frozen miss must fail")
    }
  }
}

///|
async test "a local revisit never follows an externally supplied path" {
  let r = @datasets.revisit("/dev/null", { "files": [], "terms": [] })
  assert_true(r is { "attempts": 0, "documents": [], .. })
  try
    @datasets.revisit("/dev/null", {
      "files": [{ "url": "https://example.org/untrusted" }],
      "terms": [],
    })
  catch {
    _ => return
  } noraise {
    _ => fail("Expected a disclosure citation")
  }
}
