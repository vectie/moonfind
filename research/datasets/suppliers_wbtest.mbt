///|
fn result_notice(id : String, body : String) -> Row raise {
  let html = "<h1>设备中标公告</h1><p>发布时间：2026-09-07</p><p>项目编号：A-001</p>" +
    body
  parse_award(
    html,
    id,
    "设备中标公告",
    "2026-09-07",
    national_feed().prefix + "370000/0202/20260907/" + id + ".html",
    "山东省",
  )
}

///|
test "out-of-province winning table, deduplication and role-specific location" {
  let body = "<table><tr><th>中标供应商名称</th><th>中标供应商地址</th><th>金额(元)</th></tr><tr><td>甲公司</td><td>北京市 昌平区 比对路</td><td>300</td></tr></table>"
  let a = result_notice("123456789abcdef0", body)
  let b = result_notice("123456789abcdef1", body)
  let c = result_notice(
    "123456789abcdef2", "<p>供应商名称：乙公司</p><p>供应商地址：山东省青岛市</p><p>采购人地址：北京市昌平区</p>",
  )
  let d : Dataset = {
    contract: "moonfind.dataset.v1",
    name: "fixture",
    scope: "cn",
    as_of: "2026-09-08",
    feeds: [national_feed()],
    records: [a, b, c],
  }
  assert_eq(d.suppliers("北京市昌平区").length(), 1)
  assert_eq(d.suppliers("山东省青岛市")[0].award().supplier, "乙公司")
  assert_eq(a.award().amount, "300元")
  assert_eq(a.award().region, "山东省")
  let bad = { ..d, records: [{ ..a, url: b.url, }], }
  assert_true(
    (Some(bad.suppliers("北京市昌平区")) catch { _ => None }) is None,
  )
}

///|
test "never borrow a buyer address or cross suppliers" {
  for
    body in [
      "<p>供应商名称：甲公司</p><p>采购人地址：北京市昌平区</p>",
      "<p>供应商名称：甲公司</p><p>供应商名称：乙公司</p><p>供应商地址：北京市昌平区</p>",
      "<p>未中标供应商名称：甲公司</p><p>供应商地址：北京市昌平区</p>",
      "<table><tr><th>供应商名称</th><th>供应商地址</th></tr><tr><td>甲公司</td><td>山东省青岛市</td></tr><tr><td>乙公司</td><td>北京市昌平区</td></tr></table>",
    ] {
    assert_true(
      (Some(result_notice("123456789abcdef0", body)) catch { _ => None })
      is None,
    )
  }
}

///|
test "reviewed card is pinned to its URL, publication day and structured fields" {
  let c : Card = {
    id: "12345678",
    date: "2026-01-01",
    project: "test1",
    title: "设备中标公告",
    url: "https://www.ccgp.gov.cn/cggg/dfgg/zbgg/202601/t20260101_12345678.htm",
    award: {
      supplier: "甲公司",
      address: "北京市昌平区试验路",
      amount: "6万元",
      region: "山东省",
      buyer: "甲方",
    },
  }
  let d = reviewed_awards(c.date, ToJson::to_json([c]))
  assert_eq(d.suppliers("北京市昌平区").length(), 1)
  let changed = {
    ..d,
    records: [{ ..d.records[0], title: "其他中标公告", }],
  }
  assert_true(
    (Some(changed.suppliers("北京市昌平区")) catch { _ => None }) is None,
  )
  assert_true(
    (Some(reviewed_awards(c.date, ToJson::to_json([{ ..c, id: "12345679", }]))) catch {
      _ => None
    })
    is None,
  )
}
