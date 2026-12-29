///|
test "issuer, report kind and PDF path must match the search row" {
  let raw =
    #|{"announcements":[
    #|{"secCode":"688001","secName":"甲","announcementTitle":"2024年年度报告","adjunctUrl":"finalpage/2025-04-02/123.PDF","announcementId":"123"},
    #|{"secCode":"688001","secName":"甲","announcementTitle":"2024年半年度报告","adjunctUrl":"finalpage/2024-08-01/124.PDF","announcementId":"124"},
    #|{"secCode":"688002","secName":"乙","announcementTitle":"688001年度报告","adjunctUrl":"finalpage/2025-04-03/125.PDF","announcementId":"125"},
    #|{"secCode":"688001","secName":"甲","announcementTitle":"年度报告","adjunctUrl":"https://example.org/126.PDF","announcementId":"126"},
    #|{"secCode":"688001","secName":"甲","announcementTitle":"年度报告","adjunctUrl":"finalpage/2025-04-03/999.PDF","announcementId":"127"}]}
  let files = filing_list(raw, "688001", "年度报告")
  assert_eq(files.length(), 1)
  assert_eq(files[0].date, "2025-04-02")
  assert_true(filing_list(raw, "688009", "年度报告").is_empty())
  let alt =
    #|{"data":{"list":[{"art_code":"AN123","codes":[{"stock_code":"688001","short_name":"甲"}],"notice_date":"2025-04-02 00:00:00","title":"甲2024年年度报告"}]}}
  assert_eq(
    issuer_rows(alt, "688001", "年度报告")[0].path,
    "H2_AN123_1.pdf",
  )
  assert_true(issuer_rows(alt, "688002", "年度报告").is_empty())
}

///|
test "prefer exact partner, preserve physical page number and line wraps" {
  let rows = passages(
    "封装显示驱动\u{000c}目录\u{000c}封装集创\n北方",
    ["集创北方", "封装", "显示驱动"],
  )
  assert_true(rows[0] is { "page": 3, "text": "封装集创北方", .. })
  assert_true(passages("长江募集资金存储", ["长江存储"]).is_empty())
}

///|
async test "full cited pages retain numbering and require the pinned text" {
  let root = @fs.tmpdir(prefix="pinned")
  defer @fs.rmdir(root, recursive=true)
  let url = "https://static.cninfo.com.cn/finalpage/2026-01-01/1.PDF"
  let raw = "one\u{000c}\u{000c}three\u{000c}"
  ignore(disclosure_pdf().capture(root + "/disclosures", url, false, _ => raw))
  assert_eq(filing_pages(root, url, digest(raw), true), ["one", "", "three"])
  for
    (target, expected) in [
      (url, digest("changed")),
      (url + "2", digest(raw)),
      ("https://example.org/foreign", digest(raw)),
    ] {
    try filing_pages(root, target, expected, true) catch {
      _ => continue
    } noraise {
      _ => fail("Expected a matching cached citation")
    }
  }
}
