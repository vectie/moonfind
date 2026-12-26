///|
test "sample 0" {
  let rows : Array[String] = ["[表格] 虚构样例：北湾厂二期 12英寸晶 圆产线，月产4万片，处于试产阶段。"]
  let ids = collect(rows, [], false, 2)
  assert_true(ids.any(i => rows[i].contains("月产4万片，处于试产阶段")))
}
///|
test "sample 1" {
  let rows : Array[String] = ["[API] {\"noticeTitle\"：\"晶圆制造二期项目可行性研究报告\",\"summary\"：\"拟建生产线\"}"]
  let ids = collect(rows, [], false, 2)
  assert_true(ids.any(i => rows[i].contains("晶圆制造二期项目可行性研究报告")))
}
///|
test "sample 2" {
  let rows : Array[String] = ["[OCR] 西河厂 8 吋晶园线已投产，设计产能为３万片／月。"]
  let ids = collect(rows, [], false, 2)
  assert_true(ids.any(i => rows[i].contains("西河厂 8 吋晶园线已投产")))
}
///|
test "sample 3" {
  let rows : Array[String] = ["[API] {\"announcementTitle\"：\"董事换届公告\",\"preview\"：\"晶圆项目可行性研究报告\"}"]
  let ids = collect(rows, [], false, 2)
  assert_true(ids.is_empty())
}
///|
test "sample 4" {
  let rows : Array[String] = ["[PDF] 主要子公司分析：某集成电路制造企业的总资产、营业收入及净利润。"]
  let ids = collect(rows, [], false, 2)
  assert_true(ids.is_empty())
}
///|
test "sample 5" {
  let rows : Array[String] = ["[PDF] 无关文本"]
  let ids = collect(rows, [], false, 2)
  assert_true(ids.is_empty())
}
///|
test "sample 6" {
  let rows : Array[String] = ["［ＡＰＩ］ {&quot;notice_title&quot;：&quot;碳化硅晶圆产线扩建方案&quot;,&quot;summary&quot;：&quot;尚未开工&quot;}"]
  let ids = collect(rows, [], false, 2)
  assert_true(ids.any(i => rows[i].contains("碳化硅晶圆产线扩建方案")))
}
///|
test "sample 7" {
  let rows : Array[String] = ["[API] {\"announcementTitle\"：\"办公楼改造项目方案\",\"fileName\"：\"晶圆制造厂月产能验收.pdf\",\"summary\"：\"更换办公楼照明\"}"]
  let ids = collect(rows, [], false, 2)
  assert_true(ids.is_empty())
}
///|
test "sample 8" {
  let rows : Array[String] = ["[API] {\"document_title\"：\"第二轮审核问询回复\",\"excerpt\"：\"存储技术基地Ｆ区：晶 圆制造项目洁净室工程\"}"]
  let ids = collect(rows, [], false, 2)
  assert_true(ids.any(i => rows[i].contains("晶 圆制造项目洁净室工程")))
}
///|
test "sample 9" {
  let rows : Array[String] = ["[API] {\"notice_name\"：\"第二轮审核反馈回复\",\"fileName\"：\"晶圆制造项目.pdf\",\"description\"：\"按规定组织竣工环保验收\"}"]
  let ids = collect(rows, [], false, 2)
  assert_true(ids.is_empty())
}
