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
