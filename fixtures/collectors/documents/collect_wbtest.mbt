///|
test "sample 0" {
  let rows : Array[String] = ["[表格] 新建晶圆封测生产线，建设地点为星河产业园。"]
  let ids = collect(rows, [], false, 2)
  assert_true(ids.any(i => rows[i].contains("建设地点为星河产业园")))
}
///|
test "sample 1" {
  let rows : Array[String] = ["［ＯＣＲ］ 生产线技朮攺造，计划年产晶圆六万片。"]
  let ids = collect(rows, [], false, 2)
  assert_true(ids.any(i => rows[i].contains("计划年产晶圆六万片")))
}
///|
test "sample 2" {
  let rows : Array[String] = ["[表格] 术语释义：覆晶封装是封装工艺的一种。"]
  let ids = collect(rows, [], false, 2)
  assert_true(ids.is_empty())
}
///|
test "sample 3" {
  let rows : Array[String] = ["[PDF] 无关文本"]
  let ids = collect(rows, [], false, 2)
  assert_true(ids.is_empty())
}
