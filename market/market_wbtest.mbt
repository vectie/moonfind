///|
test "issuer release day and NBS publication date resolve to Shanghai time" {
  assert_eq(published("27/03/2024 21:51", true), 1711547460L)
  assert_eq(published("2024/03/27 21:51", false), 1711547460L)
  assert_true(
    (Some(published("2024/03/27", false)) catch { _ => None }) is None,
  )
  assert_eq(
    category("2024年规模以上工业增加值增长"),
    Some("industry"),
  )
}

///|
test "disclosure feed refuses truncation and restricts sales to issuer delivery notices" {
  let header = "Total records found: 1 </div>Release Time: </span>01/05/2024 17:46</td>"
  let body = "<div class=\"headline\">Announcements and Notices</div><a href=\"/listedco/listconews/x.pdf\" target=\"_blank\">Sales Volume</a>"
  assert_eq(disclosure_page(header + body, "sales").unwrap().length(), 1)
  assert_true(
    disclosure_page(
      header + body.replace_all(old="Sales Volume", new="Board Meeting"),
      "sales",
    )
    .unwrap()
    .is_empty(),
  )
  assert_true(disclosure_page("Total records found: 135</div>", "bank") is None)
  assert_true(
    (Some(
      disclosure_page(header.replace_all(old="1 </", new="2 </") + body, "bank"),
    ) catch {
      _ => None
    })
    is None,
  )
}

///|
test "exclude adjusted and later contracts and reject invalid depth inputs" {
  assert_true(session(epoch(20261215, 93000)))
  assert_false(session(epoch(20261215, 120000)))
  assert_false(session(epoch(20261213, 103000)))
  let v : Json = {
    "total": 4,
    "list": [
      ["510050C2612M00010", 1, 2, 3, 4, 80],
      ["510050P2612M00010", 1, 2, 3, 4, 110],
      ["510050C2612A00010", 1, 2, 3, 4, 500],
      ["510050C2701M00010", 1, 2, 3, 4, 500],
    ],
  }
  let (calls, puts) = totals(v, "510050", "2612")
  assert_eq(calls, 80.0)
  assert_eq(puts, 110.0)
  let (best, sum) = depth([5, 10, 4, 20, 3, 10, 2, 10, 1, 20], true)
  assert_eq(best, 5.0)
  assert_eq(sum, 70.0)
  assert_true(
    (Some(depth([5, 10, 4, 20, 3, 10, 2, 10, 1, 20], false)) catch {
      _ => None
    })
    is None,
  )
  assert_true((Some(depth([1, 1], true)) catch { _ => None }) is None)
}
