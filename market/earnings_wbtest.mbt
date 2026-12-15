///|
test "main boards require both a share identity and venue" {
  for s in ["600000.SH", "601000.SH", "603000.SH", "605000.SH"] {
    assert_true(board(s, "上交所主板", "A股"))
  }
  for s in ["000001.SZ", "001200.SZ", "002001.SZ", "003001.SZ", "004999.SZ"] {
    assert_true(board(s, "深交所主板", "A股"))
  }
  for
    s in [
      "000000.SZ", "001199.SZ", "300001.SZ", "301001.SZ", "200001.SZ", "600000.SZ",
      "000001.SH",
    ] {
    assert_false(board(s, "深交所主板", "A股"))
  }
  for s in ["900001.SH", "688001.SH", "689001.SH", "510050.SH", "920000.BJ"] {
    assert_false(board(s, "上交所主板", "A股"))
  }
  assert_false(board("600001.SH", "上交所主板", "B股"))
  assert_false(board("600001.SH", "上交所风险警示板", "A股"))
}

///|
test "a result cannot predate guidance or silently replace a flash or later correction" {
  let guide : Json = {
    "SECUCODE": "600001.SH",
    "NOTICE_DATE": "2026-01-05 00:00:00",
    "IS_LATEST": "T",
    "PREDICT_AMT_LOWER": -20,
    "PREDICT_AMT_UPPER": -10,
    "PREYEAR_SAME_PERIOD": -30,
  }
  fn report(d : String, u : String, entered : String) -> Json {
    {
      "SECUCODE": "600001.SH",
      "NOTICE_DATE": d,
      "UPDATE_DATE": u,
      "EITIME": entered,
      "PARENT_NETPROFIT": -14,
    }
  }
  let date = "2026-04-21"
  let today = "2026-04-22"
  let r = report(date, date, "2026-04-20")
  assert_true(
    match_filings([guide], [], [r], today)
    is { "pairs": [{ "actual": -14, .. }], .. },
  )
  for
    result in [
      match_filings([guide], [r], [r], today),
      match_filings([guide, guide], [], [r], today),
      match_filings([guide], [], [r, r], today),
      match_filings([guide], [], [r], date),
      match_filings([guide], [], [report(date, today, date)], today),
      match_filings([guide], [], [report(date, date, "2026-01-05")], today),
    ] {
    assert_true(result is { "pairs": [], .. })
  }
}
