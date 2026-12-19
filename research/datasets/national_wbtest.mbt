///|
async test "title comparison uses the same cached index as full supplier extraction" {
  let root = @fs.tmpdir(prefix="award-page")
  defer @fs.rmdir(root, recursive=true)
  let feed : Feed = {
    name: "index",
    kind: "index",
    revision: "v1",
    prefix: "https://www.ggzy.gov.cn/information/pubTradingInfo/",
  }
  let id = "0011ab23cd45ef67890123"
  let term = "测试"
  let start = "2026-01-01"
  let end = "2026-12-01"
  let params = "DEAL_CLASSIFY=02&DEAL_STAGE=0202&DEAL_TIME=06&TIMEBEGIN=\{start}&TIMEEND=\{end}&PAGENUMBER=1"
  let url = feed.prefix + "getTradList/" + digest(params + "|" + term)
  let row : Json = {
    "id": id,
    "title": "测试中标",
    "publishTime": "2026-01-02",
    "provinceText": "北京",
    "informationType": "0202",
    "url": "/information/deal/html/a/110000/0202/20260102/" + id + ".html",
  }
  let data : Json = {
    "code": 200,
    "data": { "total": 2, "records": [row, row] },
  }
  ignore(feed.capture(root + "/national", url, false, _ => data.stringify()))
  let (list, report) = award_page(root, start, end, term, 1, true)
  assert_true(report is { "returned": 2, .. })
  assert_eq(list.length(), 1)
  let item = list[0]
  assert_true(item.url.contains("/html/b/"))
  ignore(
    national_feed().capture(root + "/national", item.url, false, _ => {
      "unsupported format"
    }),
  )
  assert_eq(item.read(root, true), "unsupported format")
  let (full, audit) = collect_awards(root, start, end, [term], 1, true)
  assert_true(full.records.is_empty())
  assert_true(audit is { "distinct": 1, "parsed": 0, "unsupported": [_], .. })
}
