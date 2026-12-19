///|
test "facility evidence keeps page boundaries and requires a named anchor in full-text mode" {
  let unrelated = "另一家公司12英寸晶圆厂月产能5万片"
  assert_true(facility_windows(unrelated, "甲厂", ["晶圆厂"]).is_empty())
  let report = unrelated +
    "\u{000c}甲厂对外担保\u{000c}甲\n厂一期生产线完成首台设备搬入，尚未投产。"
  let pages = facility_windows(report, "甲厂", ["甲厂", "投产"])
  assert_true(
    pages[0]
    is {
      "page": 3,
      "text": "甲厂一期生产线完成首台设备搬入，尚未投产。",
      ..
    },
  )
  assert_true(
    facility_windows(report, "", ["生产线"])[0] is { "page": 3, .. },
  )
}

///|
test "a repeated project name later on a page can supply the actual line" {
  let text = "甲厂的股东" +
    "无关资料".repeat(120) +
    "甲厂生产基地位于工业园，12英寸生产线月产能达2万片。"
  assert_true(
    facility_windows(text, "甲厂", ["甲厂"])[0] is { "text": String(s), .. } &&
    s.contains("2万片"),
  )
}

///|
test "operating documents have priority without excluding planned projects" {
  let a = Filing::{
    code: "100001",
    issuer: "甲公司",
    title: "与乙厂关联交易",
    path: "a",
    date: "2026-04-27",
  }
  let b = { ..a, title: "乙厂生产线项目进展", path: "b", }
  let c = { ..a, title: "2025年年度报告", path: "c", }
  assert_eq(facility_order([a, c, b], "乙厂").map(x => x.path), [
    "b", "c", "a",
  ])
}

///|
test "production address recovery does not substitute a registered office" {
  let pages = location_pages(
    [
      "注册地址：甲城科技路123号。公司是一家12英寸晶圆厂，拥有两条生产线。",
      "公司8英寸晶圆厂实施地点为乙城经开区创业路26号。", "本项目建设地点位于临港产业园，建设化肥生产线。",
    ],
    ["晶圆厂", "英寸"],
  )
  assert_eq(pages.length(), 1)
  assert_eq(pages[0].1, 2)
  assert_true(pages[0].2.contains("创业路26号"))
}
