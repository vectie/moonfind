fn has(s : String, ks : Array[String]) -> Bool { ks.any(k => s.contains(k)) }
fn clean(line : String) -> String {
  let s = line.replace_all(old=" ",new=""); let b = StringBuilder::new()
  for c in s.iter() { let n = c.to_int(); if n > 32 && n != 12288 && n != 160 { b.write_char((if n >= 65281 && n <= 65374 { n - 65248 } else { n }).unsafe_to_char()) } }
  b.to_string().to_lower().replace_all(old="技朮",new="技术").replace_all(old="攺",new="改").replace_all(old="–",new="-") }
fn title(s : String) -> String {
  let mut key = false; let mut take = false
  for x in s.replace_all(old="\\\"",new="'").split("\"") { let t = x.to_string(); if take { return t }; take = key && t == ":"; key = ["announcementtitle","noticetitle","bulletintitle","doctitle","title","公告标题"].any(k => k == t.replace_all(old="_",new="")) }
  "" }
fn skip(s : String, a : Bool) -> Bool { if a { has(s,["年报","年度报告","季度报告","法律意见","担保"]) } else { has(s,["释义","的缩写"]) } }
fn context(s : String, q : Array[String]) -> Bool { has(s,["项目","生产线","工程","设备"]) && (has(s,["年产","封测","建设","改造","投产"]) || q.any(k => { let t = clean(k); t != "" && s.contains(t) })) }
fn rank(s : String, a : Bool, q : Array[String]) -> Int {
  if skip(s,a) { -1 } else if has(s,["可行性","环境影响","环评","环审批"]) { 0 } else if has(s,["建设方案","技术改造","技改","扩能","扩产","募投项目","投资建设","建设地点","建设地址","项目备案"]) || (s.contains("方案") && has(s,["项目","工程"])) || (!a && context(s,q)) { 1 } else if a && has(s,["募集说明书","招股说明书","问询函回复"]) { 2 } else { -1 } }
fn audit(rows : Array[String], terms : Array[String]) -> Array[Int] {
  let out : Array[Int] = []
  for i, line in rows { let s = clean(line); if !s.starts_with("miss[") { continue }; let a = s.starts_with("miss[api]"); let t = if a { title(s) } else { s }; if !skip(t,a) && (has(t,["可行","环境影响","环评","环审","技术改","技改","扩能","扩产","筹建","建设地","建设地址","建设方案","项目备案","募投","投资建设"]) || (t.contains("方案") && has(t,["项目","工程"])) || (if a { has(t,["募集说明书","招股说明书","问询函回复"]) } else { context(t,terms) || (t.contains("年产") && has(t,["晶圆","封装","厂房"])) })) { out.push(i) } }
  out }
fn collect(rows : Array[String], terms : Array[String], links : Bool, depth : Int) -> Array[Int] {
  if links { return audit(rows,terms) }; let out : Array[Int] = []
  for r in 0..<3 { for i, line in rows { let s = clean(line); let a = s.starts_with("[api]"); if rank(if a { title(s) } else { s },a,terms) == r { out.push(i) } } }; out }