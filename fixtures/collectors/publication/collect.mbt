fn has(s : String, words : Array[String]) -> Bool {
  for w in words {
    if s.contains(w) { return true }
  }
  false
}

fn link_score(s : String) -> Int {
  if s.contains("环评") || s.contains("排污许可") || s.contains("项目备案") { return 4 }
  if s.contains("晶圆") || s.contains("集成电路") || s.contains("12英寸") { return 3 }
  if s.contains("产能") || s.contains("投产") || s.contains("新线") || s.contains("厂址") { return 3 }
  if s.contains("fab") || s.contains("factory") || s.contains("plant") { return 1 }
  0
}

fn body_score(s : String) -> Int {
  if s.contains("招聘") || s.contains("加入我们") || s.contains("版权") { return -1 }
  if s.contains("首页") || s.contains("导航") || s.contains("登录") || s.contains("隐私") { return -1 }
  if s.contains("投资者关系") || s.contains("新闻中心") || s.contains("联系我们") { return -1 }
  if s.contains("厂址") || s.contains("投产") || s.contains("产能") { return 4 }
  if s.contains("环评") || s.contains("排污许可") || s.contains("12英寸") { return 4 }
  if s.contains("晶圆") || s.contains("集成电路") || s.contains("产线") || s.contains("制造工艺") { return 2 }
  if s.contains("新线") || s.contains("期") || s.contains("制程") { return 1 }
  0
}

fn collect(rows : Array[String], terms : Array[String], links : Bool, depth : Int) -> Array[Int] {
  let out : Array[Int] = []
  if depth > 5 { return out }
  let cap = if links { 9 } else { 6 }
  let low : Array[String] = []
  for t in terms { low.push(t.to_lower()) }
  let idx : Array[Int] = []
  let sc : Array[Int] = []
  for i, line in rows {
    let s = line.to_lower()
    let v = if links { link_score(s) } else { body_score(s) }
    if v > 0 || (v == 0 && has(s, low)) { idx.push(i); sc.push(v) }
  }
  let used : Array[Bool] = []
  for k in 0..<idx.length() { used.push(false) }
  let mut level = 4
  while out.length() < cap && level >= 0 {
    for k in 0..<idx.length() {
      if out.length() >= cap { break }
      if !used[k] && sc[k] == level { used[k] = true; out.push(idx[k]) }
    }
    level = level - 1
  }
  out
}