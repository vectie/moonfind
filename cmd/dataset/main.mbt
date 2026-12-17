///|
async fn run(args : Array[String]) -> Json {
  if args is [root, "list"] {
    return ToJson::to_json(@datasets.inventory(root))
  }
  if args is [root, "publish", file] {
    let j = @json.parse(@fs.read_file(file).text(), reject_duplicate_keys=true)
    let data : @datasets.Dataset = @json.from_json(j)
    guard ToJson::to_json(data) == j else { fail("Unexpected dataset fields") }
    ignore(data.publish(root))
    return data.catalog()
  }
  guard args is [root, id, ..] else {
    fail(
      "dataset ROOT DIGEST catalog | lookup ID | search INTERFACE QUERY LIMIT",
    )
  }
  let snapshot = @datasets.load(root, id)
  match args {
    [_, _, "changes", older] => snapshot.changes(@datasets.load(root, older))
    [_, _, "catalog"] => snapshot.catalog()
    [_, _, "lookup", key] => ToJson::to_json(snapshot.lookup(key))
    [_, _, "search", feed, q, n] =>
      snapshot.search(feed, q, @string.parse_int(n))
    _ => fail("Invalid read method")
  }
}

///|
async fn main {
  println(run(@env.args()[1:].to_owned()).stringify(indent=2)) catch {
    e => {
      @stdio.stderr.write("MoonFind: \{e}\n")
      @env.exit(1)
    }
  }
}
