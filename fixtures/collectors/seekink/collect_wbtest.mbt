///|
test "sample 0" {
  let rows : Array[String] = ["虚构样本：电子墨水膜的微米级精密涂布工艺需要专用设备。"]
  let ids = collect(rows, [], false, 2)
  assert_true(ids.any(i => rows[i].contains("微米级精密涂布工艺")))
}
///|
test "sample 1" {
  let rows : Array[String] = ["虚构样本：驱动波形决定粒子运动轨迹；由于工艺空白，电子墨水膜片难以调校。"]
  let ids = collect(rows, [], false, 2)
  assert_true(ids.any(i => rows[i].contains("由于工艺空白")))
}
///|
test "sample 2" {
  let rows : Array[String] = ["虚构样本：已建成覆盖大、中、小尺寸、柔性、UV及全层压工艺的产线体系。"]
  let ids = collect(rows, [], false, 2)
  assert_true(ids.any(i => rows[i].contains("覆盖大、中、小尺寸、柔性、UV及全层压工艺")))
}
///|
test "sample 3" {
  let rows : Array[String] = ["虚构样本：无尘车间内，AOI视觉检测设备逐片筛查模组缺陷。"]
  let ids = collect(rows, [], false, 2)
  assert_true(ids.any(i => rows[i].contains("AOI视觉检测设备逐片筛查模组缺陷")))
}
///|
test "sample 4" {
  let rows : Array[String] = ["Fictional example： The automated production line laminates display modules in a cleanroom."]
  let ids = collect(rows, [], false, 2)
  assert_true(ids.any(i => rows[i].contains("automated production line")))
}
///|
test "sample 5" {
  let rows : Array[String] = ["电子纸物流标签改善仓储可视化并提高配送操作自动化水平。"]
  let ids = collect(rows, [], false, 2)
  assert_true(ids.is_empty())
}
///|
test "sample 6" {
  let rows : Array[String] = ["车间招聘：自动化生产线设备操作员。"]
  let ids = collect(rows, [], false, 2)
  assert_true(ids.is_empty())
}
///|
test "sample 7" {
  let rows : Array[String] = ["工艺处负责人出席了新品发布会。"]
  let ids = collect(rows, [], false, 2)
  assert_true(ids.is_empty())
}
///|
test "sample 8" {
  let rows : Array[String] = ["首页 关于我们 新闻中心 联系我们"]
  let ids = collect(rows, [], false, 2)
  assert_true(ids.is_empty())
}
///|
test "sample 9" {
  let rows : Array[String] = ["虚构样本：封装线上，机械臂完成模组定位，每小时产出860片。"]
  let ids = collect(rows, [], false, 2)
  assert_true(ids.any(i => rows[i].contains("机械臂完成模组定位")))
}
