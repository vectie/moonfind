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
    preview: "",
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
test "index fragments guide recovery, but only literal PDF occurrences can supply evidence" {
  let raw =
    #|{"announcements":[
    #|{"secCode":"600001","secName":"长江","announcementTitle":"生产线项目投产公告","adjunctUrl":"finalpage/2025-01-01/11.PDF","announcementId":"11","announcementContent":"<em>长江</em>公司的资金<em>存储</em>账户"},
    #|{"secCode":"600002","secName":"晶圆","announcementTitle":"2024年年度报告","adjunctUrl":"finalpage/2025-01-02/12.PDF","announcementId":"12","announcementContent":"<em>长江</em> <em>存储</em>晶圆生产线投产"},
    #|{"secCode":"600003","secName":"甲厂","announcementTitle":"会议","adjunctUrl":"finalpage/2025-01-03/13.PDF","announcementId":"13","announcementContent":null}]}
  let rows = filing_list(raw, "", "")
  assert_eq(rows.length(), 3)
  assert_eq(facility_order(rows, "长江存储")[0].code, "600002")
  assert_eq(facility_order(rows, "长江存储", retry=true).map(f => f.code), [
    "600002",
  ])
  assert_true(
    facility_windows("其他晶圆生产线已投产", "长江存储", [
      "投产",
    ]).is_empty(),
  )
}

///|
test "a progress reread binds milestones to a named page and preserves risk wording" {
  let results = operating_pages(
    [
      "甲厂新建8英寸生产线。",
      "其他生产线已投产",
      "股东甲厂" +
      "无关".repeat(230) +
      "甲\n厂规划年产十万片，已进入风险量产阶段。",
    ],
    ["甲厂"],
  )
  assert_eq(results.length(), 1)
  assert_eq(results[0].1, 3)
  assert_true(
    results[0].2.contains(
      "甲厂规划年产十万片，已进入风险量产阶段",
    ),
  )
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
