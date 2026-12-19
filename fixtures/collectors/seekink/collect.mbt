fn mf_has(s : String, keys : Array[String]) -> Bool {
  for key in keys { if s.contains(key) { return true } }
  false
}
fn mf_path(s : String, p : String) -> Bool {
  mf_has(s, [" /" + p, " https://www.seekink.cn/" + p, " https://seekink.cn/" + p, " http://www.seekink.cn/" + p, " http://seekink.cn/" + p])
}
fn mf_link(s : String, depth : Int) -> Int {
  if depth == 0 {
    for host in [" https://www.seekink.cn", " https://seekink.cn", " http://www.seekink.cn", " http://seekink.cn"] {
      if mf_has(s, [host + " ", host + "/ ", host + "/index.aspx "]) { return 140 }
    }
    return 0
  }
  if depth == 1 && mf_path(s, "abouts.aspx?cid=19 ") { return 96 }
  if depth == 1 && mf_path(s, "news.aspx?cid=23 ") { return 95 }
  if !mf_path(s, "news-detail.aspx?") { return 0 }
  if mf_has(s, ["半年度总结会", "半年经营总结"]) { return 140 }
  if depth >= 2 && s.contains("ecovadis") && s.contains("铜牌") { return 130 }
  if s.contains("电子纸赛道打开显示新空间") || (s.contains("经济日报") && s.contains("电子纸")) { return 125 }
  if mf_has(s, ["从一条人工产线", "智变融入链上协同"]) { return 120 }
  if mf_has(s, ["数智工厂", "无尘车间", "数字化改造", "全自动产线", "自动化生产线"]) { return 78 }
  if mf_has(s, ["电子纸", "模组"]) && mf_has(s, ["生产线", "制造基地", "投产", "封装工艺"]) { return 65 }
  0
}
fn mf_body(s : String) -> Int {
  if mf_has(s, ["all rights reserved", "版权所有", "隐私政策", "招聘", "人事专线", "job openings"]) { return 0 }
  let line = mf_has(s, ["产线", "生产线", "封装线", "贴合线", "production line", "assembly line", "packaging line"])
  let modu = mf_has(s, ["模组", "epd module", "display module", "e-paper module", "large-sized modules"])
  let plant = mf_has(s, ["制造基地", "生产基地", "厂区", "manufacturing base", "manufacturing facility"])
  let room = mf_has(s, ["车间", "洁净室", "cleanroom", "clean room"])
  let step = mf_has(s, ["贴合", "层压", "邦定", "绑定", "封装", "点胶", "上下料", "uv固化", "lamination", "bonding"])
  let auto = mf_has(s, ["自动化", "全自动", "automated", "automatic manufacturing", "automatic production"])
  let output = mf_has(s, ["产量", "产能", "良率", "每小时", "片/小时", "mass production capacity", "units per hour"])
  let equip = mf_has(s, ["设备", "equipment"])
  if line && s.contains("工艺") && mf_has(s, ["覆盖", "层压", "柔性", "uv"]) { return 135 }
  if mf_has(s, ["aoi", "自动光学检测", "视觉检测", "optical inspection"]) && (room || line || modu || mf_has(s, ["瑕疵", "缺陷"])) { return 124 }
  if mf_has(s, ["mes（", "mes (", "制造执行系统", "manufacturing execution system", "mes系统"]) && (line || modu || mf_has(s, ["制程", "追溯", "traceab"])) { return 123 }
  if mf_has(s, ["机械臂", "robotic arm"]) && (line || room || modu) { return 122 }
  if s.contains("工艺") && ((s.contains("涂布") && (modu || mf_has(s, ["电子纸", "电子墨水膜"]))) || (s.contains("驱动波形") && s.contains("电子墨水膜片"))) { return 118 }
  if step && (line || room || (modu && (equip || auto || output || s.contains("工艺")))) { return 112 }
  if mf_has(s, ["自动化率", "automation rate"]) && mf_has(s, ["%", "％", "百分之"]) { return 103 }
  if (line || plant || room || modu) && output { return 98 }
  if line && auto && s != "自动化生产线" && s != "automated production line" { return 91 }
  if (room || plant) && auto && (equip || mf_has(s, ["运转", "投产"])) { return 89 }
  if plant && mf_has(s, ["厂区总建筑面积", "automatic manufacturing base"]) { return 82 }
  if (line || room) && equip && mf_has(s, ["检测", "调试", "工序", "工艺", "inspection"]) { return 81 }
  if modu && mf_has(s, ["entered mass production", "已量产", "实现量产", "批量投产"]) { return 69 }
  if line && ((s.contains("专利") && s.contains("已转化至生产线")) || s.contains("只有一条人工产线")) { return 57 }
  0
}
fn collect(rows : Array[String], terms : Array[String], links : Bool, depth : Int) -> Array[Int] {
  let out : Array[Int] = []
  if links && (depth < 0 || depth >= 5) { return out }
  let scores = Array::make(rows.length(), 0)
  for i, line in rows {
    let s = line.to_lower()
    let base = if links { mf_link(" " + s + " ", depth) } else { mf_body(s) }
    let mut score = base
    if !links && base > 0 {
      for term in terms { if score < base + 3 && term.length() > 0 && s.contains(term.to_lower()) { score = score + 1 } }
    }
    scores[i] = score
  }
  let limit = if !links { 6 } else if depth == 0 { 1 } else if depth == 1 { 4 } else if depth == 2 { 3 } else { 2 }
  while out.length() < limit {
    let mut best = -1
    let mut high = 0
    for i, score in scores {
      if score > high {
        best = i
        high = score
      }
    }
    if best < 0 { break }
    out.push(best)
    scores[best] = 0
    if links { for i, score in scores { if score == high { scores[i] = 0 } } }
  }
  out
}