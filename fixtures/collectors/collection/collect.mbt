fn norm(line : String) -> String { let s = line.replace_all(old=" ",new="")
  s.replace_all(old="　",new="").replace_all(old="\n",new="").replace_all(old="\r",new="").replace_all(old="\t",new="").replace_all(old="\\n",new="").replace_all(old="<p>",new="").replace_all(old="<br>",new="").replace_all(old="<br/>",new="").replace_all(old="［",new="[").replace_all(old="］",new="]").replace_all(old="ＡＰＩ",new="api").replace_all(old="ａｐｉ",new="api").replace_all(old="／",new="/").replace_all(old="：",new=":").replace_all(old="＂",new="\"").replace_all(old="&quot;",new="\"").to_lower() }
fn field(s : String, ks : Array[String]) -> String { let mut p = ""; let mut hit = false; for x in s.split("\"") { let q = x.to_string(); if hit { return q }; hit = q == ":" && ks.any(k => p == k); p = q.replace_all(old="_",new="") }; "" }
fn fab(s : String, ts : Array[String]) -> Bool { ["晶圆","晶圓","晶园","晶元","集成电路","wafer","碳化硅","存储器","存储技术"].any(k => s.contains(k)) || ts.any(k => { let w = norm(k); w != "" && s.contains(w) }) }
fn e(s : String) -> Bool { ["厂址","厂区","建设地点","产线","生产线","片/月","月产","设计产能","生产规模","工艺节点","纳米","试产","试生产","投产","量产","扩产","环评","验收"].any(k => s.contains(k)) }
fn d(s : String) -> Bool { ["可行性","方案","项目","批复","环评","验收","技改"].any(k => s.contains(k)) }
fn l(s : String) -> Bool { ["厂务","无尘室","洁净室","输变电","fullscal"].any(k => s.contains(k)) }
fn q(s : String) -> Bool { ["问询","反馈","招股","核查意见"].any(k => s.contains(k)) }
fn b(s : String) -> Bool { ["年度报告","年报","年報","利润分配","回购","股权激励","董事换届"].any(k => s.contains(k)) }
fn audit(s : String, t : String, v : String, ts : Array[String]) -> Bool {
  s.has_prefix("miss[") && fab(t + " " + v,ts) && (if t == "" { e(v) || l(v) } else { ((d(t) || e(t)) && fab(t,ts)) || ((d(t) || q(t)) && (e(v) || l(v) || d(v))) || (fab(v,ts) && d(v) && e(v)) }) }
fn collect(rows : Array[String], terms : Array[String], links : Bool, depth : Int) -> Array[Int] {
  let out : Array[Int] = []
  for r in 0..<3 { for i, line in rows { let s = norm(line); let a = s.has_prefix("[api]") || s.has_prefix("miss[api]")
    let t = if a { field(s,["announcementtitle","announcementname","title","noticetitle","noticename","documenttitle","doctitle","公告标题","公告名称","标题"]) } else { "" }
    let v = if a { field(s,["preview","summary","snippet","abstract","excerpt","description","content","text","摘要","正文"]) } else { s }
    if a && (t == "" || b(t)) { continue }
    if links { if r == 0 && audit(s,t,v,terms) { out.push(i) }; continue }
    let w = t + " " + v; if fab(w,terms) && ((r == 0 && a && !q(t) && (d(t) || e(t)) && (fab(t,terms) || e(v))) || (r == 1 && !a && e(v)) || (r == 2 && a && q(t) && (e(w) || l(v) || d(v)))) { out.push(i) }
  } }; out }