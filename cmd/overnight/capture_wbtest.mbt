///|
test "an issuer's nominal disclosure date never overrides publication clocks" {
  let record : Json = {
    "title": "签订合同",
    "art_code": "AN1",
    "notice_date": "2026-11-17 00:00:00",
    "display_time": "2026-11-19 09:14:58:567",
    "eiTime": "2026-11-19 09:15:04:000",
    "codes": [
      { "market_code": "0", "stock_code": "002123" },
      { "market_code": "1", "stock_code": "688000" },
    ],
  }
  let item = filing(record).unwrap()
  assert_eq(item.published, "2026-11-19 09:14:58")
  assert_eq(item.available, "2026-11-19 09:15:04")
  assert_true(item.codes is ["002123.SZ"])
  assert_true(filing({ "notice_date": "2026-11-18" }) is None)
}

///|
test "edits after development cannot change a query's examples or counts" {
  let a = release(
    {
      "create_time": "2026-11-16 18:00:01",
      "update_time": "2026-11-17 00:00:01",
      "id": 3,
      "rich_text": "政策更新",
      "ext": "",
      "is_delete": 0,
    },
    "policy",
  ).unwrap()
  let q : Json = {
    "policy": ["更新"],
    "industry": [],
    "filing": [],
    "avoid": [],
  }
  assert_true(
    search([a], q, "2026-11-16")
    is { "policy": [{ "matches": 0, "example": Null, .. }], .. },
  )
  assert_true(
    search([a], q, "2026-11-17") is { "policy": [{ "matches": 1, .. }], .. },
  )
}

///|
test "invalid hours and date-only notices are not timestamped" {
  for bad in ["2026-12-10", "2026-11-04 24:07:05", "2026-12-10 12:70:33"] {
    let value = Some(clock(bad)) catch { _ => None }
    assert_true(value is None)
  }
}
