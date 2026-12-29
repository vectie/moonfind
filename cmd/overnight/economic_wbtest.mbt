///|
test "broker dates use later archive publication, never midnight at the start of a report day" {
  let r = estimate({
    "publishDate": "2026-11-16 00:00:00",
    "infoCode": "AP20261117000",
    "orgCode": "a",
    "stockCode": "000001",
    "title": "分析",
    "predictThisYearEps": "1.2",
    "predictNextYearEps": "1.3",
  })
  assert_true(
    r
    is Some(
      {
        "at": "2026-11-17 23:59:59",
        "code": "000001.SZ",
        "next": Number(1.3, ..),
        ..
      },
    ),
  )
  assert_true(estimate({ "stockCode": "000001" }) is None)
}

///|
test "annual statement may not be used before its most recent update" {
  let x = accounts(
    {
      "SECUCODE": "600001.SH",
      "REPORTDATE": "2025-12-31",
      "SECURITY_TYPE": "A股",
      "EITIME": "2026-03-04 11:29:00",
      "UPDATE_DATE": "2026-11-18 00:00:00",
      "NOTICE_DATE": "2026-03-04 00:00:00",
      "TOTAL_OPERATE_INCOME": 100,
      "PARENT_NETPROFIT": 10,
      "BASIC_EPS": 2,
    },
    "2025-12-31",
  )
  assert_true(x is Some({ "at": "2026-11-18 23:59:59", .. }))
}
