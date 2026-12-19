///|
fn main {
  let (rows, terms, links, depth) : (Array[String], Array[String], Bool, Int) =
    @json.from_json(@json.parse(@env.args()[1])) catch { _ => abort("bad input") }
  println(Json(collect(rows, terms, links, depth)).stringify())
}
