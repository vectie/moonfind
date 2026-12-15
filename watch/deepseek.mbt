///|
/// Accept source records, never model prose, chat prompts or encrypted bytes.
fn deepseek(data : Json) -> Array[Hit] raise {
  let rows : Array[Json] = []
  match data {
    { "results": Array(items), .. } => rows.append(items)
    { "content": Array(parts), .. } => {
      let mut found = false
      for part in parts {
        if part
          is { "type": "web_search_tool_result", "content": Array(items), .. } {
          found = true
          for item in items {
            if item is { "type": "web_search_result", .. } {
              rows.push(item)
            }
          }
        }
      }
      guard found else { fail("No web search tool results") }
    }
    _ => fail("Expected DeepSeek Search or Messages response")
  }
  guard rows.length() <= 100 else { fail("Too many results") }
  let hits : Array[Hit] = []
  for row in rows {
    let title = get(row, "title")
    let url = get(row, "url")
    let date = get(row, "date")
    if link(url) && !title.is_blank() && title.length() <= 480 {
      hits.push(record("deepseek", title, url, date, date, "index-only"))
    }
  }
  if !rows.is_empty() && hits.is_empty() {
    fail("No usable search links")
  }
  hits
}

///|
fn chinese(q : String) -> Bool {
  q.iter().any(c => c.to_int() >= 0x4e00 && c.to_int() <= 0x9fff)
}

///|
pub async fn import_deepseek(
  root : String,
  topic : String,
  file : String,
) -> String {
  let query = clean(topic)
  guard chinese(query) && query.length() <= 200 else {
    fail("Expected Chinese topic")
  }
  let hits = deepseek(
    @json.parse(@fs.read_file(file).text(), reject_duplicate_keys=true),
  )
  @fs.mkdir(root, recursive=true, allow_exist=true, permission=0o700)
  let snapshot = root + "/" + hash(query) + ".json"
  let previous = if @fs.exists(snapshot) {
    let prior : Snapshot = @json.from_json(
      @json.parse(@fs.read_file(snapshot).text(), reject_duplicate_keys=true),
    )
    guard prior.query == query && prior.schema == "moonfind.watch.v1" else {
      fail("Changed topic")
    }
    prior.records
  } else {
    []
  }
  save(
    snapshot,
    merge(query, previous, ["deepseek"], { "deepseek": hits }, @async.now()),
  )
}

///|
async fn search_deepseek(query : String) -> Array[Hit] {
  guard @env.get_env_var("MOONFIND_DEEPSEEK_SEARCH_BIN") is Some(exe) &&
    exe.has_prefix("/") else {
    fail("Configure MoonClaw deepseek_search")
  }
  let r = @shell.Cmd(exe, ["--paid-search", query]).output(
    max_output_bytes=1048576,
  )
  r.check()
  deepseek(@json.parse(r.stdout(), reject_duplicate_keys=true))
}
