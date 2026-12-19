///|
async fn run(args : Array[String]) -> Json {
  if args is [root, "revisit", query] {
    return @datasets.revisit(root, @json.parse(query))
  }
  if args is [root, "discover", epoch, query, .. opts] {
    guard opts is ([] | ["--offline"]) else { fail("Expected [--offline]") }
    return @datasets.discover(root, epoch, @json.parse(query), !opts.is_empty())
  }
  if args is [root, "collectors", .. words] {
    return @datasets.collectors(root, words.join(" "))
  }
  if args is [root, "origins", .. words] {
    return @datasets.origins(root, words.join(" "))
  }
  if args is [root, "disclosures", epoch, query, .. opts] {
    guard opts is ([] | ["--offline"]) else { fail("Expected [--offline]") }
    return @datasets.disclosures(
      root,
      epoch,
      @json.parse(query),
      !opts.is_empty(),
    )
  }
  if args is [root, "collect-awards", start, end, page, .. terms] {
    let (d, report) = @datasets.collect_awards(
      root,
      start,
      end,
      terms.to_owned(),
      @string.parse_int(page),
      false,
    )
    ignore(d.publish(root))
    return report
  }
  if args is [root, "reviewed-awards", day, path] {
    let d = @datasets.reviewed_awards(
      day,
      @json.parse(@fs.read_file(path).text(), reject_duplicate_keys=true),
    )
    ignore(d.publish(root))
    return d.catalog()
  }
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
    [_, _, "suppliers", locality] =>
      ToJson::to_json(snapshot.suppliers(locality))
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
