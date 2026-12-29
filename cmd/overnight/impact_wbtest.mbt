///|
test "the body audit sees the matching clause even when a different sentence was excluded" {
  let e : Event = {
    id: "AN123",
    published: "2026-12-01 16:00:00",
    available: "2026-12-01 16:00:01",
    title: "公司此前曾发布风险提示。已签订供货协议。",
    source: "body",
    codes: ["600010.SH"],
    link: "",
  }
  let q : Json = {
    "filing": [],
    "wire": [],
    "body": ["供货协议"],
    "product": [],
    "avoid": ["风险提示"],
  }
  assert_true(
    impact_lookup([e], q, audit=true)
    is { "body": [{ "usable": 1, "raw": 1, .. }], .. },
  )
  assert_true(
    impact_lookup(
      [{ ..e, title: "供货协议风险提示。", }],
      q,
      audit=true,
    )
    is { "body": [{ "usable": 0, "raw": 1, .. }], .. },
  )
  assert_eq(article_url(e.id), "https://pdf.dfcfw.com/pdf/H2_AN123_1.pdf")
  assert_false(substantive(e))
  assert_true(substantive({ ..e, source: "filing", title: "中标项目", }))
}
