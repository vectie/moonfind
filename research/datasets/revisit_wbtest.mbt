///|
async test "reopen known primary disclosures by part or keyword, independent of online availability" {
  let root = @fs.tmpdir(prefix="shelf")
  defer @fs.rmdir(root, recursive=true)
  let feed = disclosure_pdf()
  let url = feed.prefix + "finalpage/2024-04-26/1.PDF"
  let raw = "前言\u{000c}芯片产品型号XY501显示芯片应用于显示器\u{000c}甲公司采购封装测试"
  ignore(feed.capture(root + "/disclosures", url, false, _ => raw))
  let file = fn(hash : String) -> Json {
    {
      "code": "688001",
      "issuer": "甲",
      "title": "年报",
      "url": url,
      "date": "2024-04-26",
      "digest": hash,
    }
  }
  let item = file(digest(raw))
  let sample = revisit(root, { "files": [item, item], "terms": [] })
  assert_true(
    sample
    is {
      "attempts": 1,
      "documents": [{ "passages": [{ "page": 2, .. }], .. }],
      ..
    },
  )
  let detail = revisit(root, { "files": [item], "terms": ["封装测试"] })
  assert_true(
    detail is { "documents": [{ "passages": [{ "page": 3, .. }], .. }], .. },
  )
  if item is Object(o) {
    o["near"] = 2
  }
  let adjacent = revisit(root, { "files": [item], "terms": ["相邻页"] })
  assert_true(
    adjacent
    is {
      "documents": [
        {
          "passages": [{ "page": 1, .. }, { "page": 2, .. }, { "page": 3, .. }],
          ..
        },
      ],
      ..
    },
  )
  let stale = revisit(root, {
    "files": [file(digest("changed"))],
    "terms": ["芯片"],
  })
  assert_true(stale is { "failures": [_], "documents": [], .. })
  assert_true(
    model_pages("公司芯片专利号CN123456789A及ISO9001管理体系").is_empty(),
  )
}

///|
test "search markup can split a company name between highlights" {
  let raw =
    #|{"code":0,"data":{"list":[{"title":"<font>甲</font><font>科技</font>客户验证","url":"https://finance.sina.com.cn/item/a.shtml"}]}}
  assert_eq(
    directory_urls(
      raw,
      { ..sample_query("客户认证"), subject: "甲科技", },
      { site: "", english: "", },
    ),
    ["https://finance.sina.com.cn/item/a.shtml"],
  )
}
