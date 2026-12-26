///|
test "sample 0" {
  let rows : Array[String] = ["中芯国际-芯片代工厂介绍","厂址：上海市浦东新区张江路18号","厂址：北京经济技术开发区（亦庄）, 文昌大道18号","晶圆代工解决方案"]
  let ids = collect(rows, [], false, 2)
  assert_true(ids.any(i => rows[i].contains("厂址：上海市浦东新区张江路18号")))
}
///|
test "sample 1" {
  let rows : Array[String] = ["南通市生态环境局","2026年南通市生态环境志愿服务培训成功举办","职工运动会圆满举行"]
  let ids = collect(rows, [], false, 2)
  assert_true(ids.is_empty())
}
///|
test "sample 2" {
  let rows : Array[String] = ["南通市生态环境局","江苏海宝资源循环集团有限公司《危险废物经营许可证》审核","晶圆制造项目环评批复：12英寸产线，产能每月4万片，2026年投产"]
  let ids = collect(rows, [], false, 2)
  assert_true(ids.any(i => rows[i].contains("晶圆制造项目环评批复")))
}
