///|
#derive(ToJson, FromJson)
priv struct Snapshot {
  schema : String
  query : String
  checked : Int64
  counts : Map[String, Int32]
  failed : Array[String]
  records : Array[Hit]
  added : Array[String]
  changed : Array[String]
}

///|
/// Ranks can move. An item falling outside a top page is not a deletion.
/// Prefer a direct free paper over a metadata mirror, even during outages.
fn merge(
  query : String,
  prev : Array[Hit],
  sources : Array[String],
  batches : Map[String, Array[Hit]],
  now : Int64,
) -> Snapshot {
  let seen : Map[String, Hit] = Map([])
  for h in prev {
    seen[h.key] = h
  }
  let added = []
  let changed = []
  let records = []
  let handled = Set([])
  let counts = Map([])
  let failed = []
  for source in sources {
    guard batches.get(source) is Some(rows) else {
      failed.push(source)
      continue
    }
    counts[source] = rows.length()
    for item in rows {
      if handled.contains(item.key) {
        continue
      }
      let current = match seen.get(item.key) {
        None => {
          added.push(item.key)
          item
        }
        Some(old) if old.access == "free-paper" && item.access != "free-paper" =>
          old
        Some(old) => {
          if ToJson::to_json(old) != ToJson::to_json(item) {
            changed.push(item.key)
          }
          item
        }
      }
      handled.insert(item.key)
      records.push(current)
    }
  }
  for h in prev {
    if !handled.contains(h.key) {
      records.push(h)
    }
  }
  {
    schema: "moonfind.watch.v1",
    query,
    checked: now,
    counts,
    failed,
    records,
    added,
    changed,
  }
}

///|
async fn refresh(
  root : String,
  query : String,
  live : Bool,
  manual : Bool,
) -> String {
  let sources = ["arxiv", "wiki", "news", "datacite"]
  if manual &&
    chinese(query) &&
    @env.get_env_var("MOONFIND_PAID_DEEPSEEK") == Some("1") {
    sources.push("deepseek")
  }
  let file = root + "/" + hash(query) + ".json"
  let old = if live {
    // The two additional discovery-only providers do not enter a saved
    // snapshot or a model packet.
    sources.push("openalex")
    sources.push("crossref")
    []
  } else if @fs.exists(file) {
    let prev : Snapshot = @json.from_json(
      @json.parse(@fs.read_file(file).text(), reject_duplicate_keys=true),
    )
    guard prev.query == query && prev.schema == "moonfind.watch.v1" else {
      fail("Changed topic")
    }
    prev.records
  } else {
    []
  }
  let batches : Map[String, Array[Hit]] = Map([])
  @async.with_task_group(group => {
    for name in sources {
      let provider = name
      group.spawn_bg(() => {
        let result = fetch(
          provider,
          query,
          old.iter().any(h => h.source == provider),
        ) catch {
          _ => return
        }
        batches[provider] = result
      })
    }
  })
  let result = merge(query, old, sources, batches, @async.now())
  guard result.failed.length() < sources.length() else {
    fail("No provider answered. Last snapshot unchanged.")
  }
  if live {
    ToJson::to_json(result).stringify()
  } else {
    save(file, result)
  }
}

///|
async fn save(file : String, result : Snapshot) -> String {
  let body = ToJson::to_json(result).stringify()
  let temp = file + "." + hash(body) + ".tmp"
  @fs.write_file(temp, body, permission=0o600, create_mode=CreateNew)
  @fs.rename(temp, file, replace=true)
  body
}

///|
/// Search is ephemeral. Watch persists one topic. Follow refreshes every
/// six hours in the foreground. Snapshot is strictly offline.
pub async fn run(mode : String, root : String, topic : String) -> String {
  let query = clean(topic)
  guard !query.is_blank() && query.length() <= 200 && query != "q-fin:" else {
    fail("Invalid topic")
  }
  match mode {
    "book-watch" | "book-snapshot" => {
      let raw = run(
        if mode == "book-watch" {
          "watch"
        } else {
          "snapshot"
        },
        root,
        query,
      )
      let snap : Snapshot = @json.from_json(
        @json.parse(raw, reject_duplicate_keys=true),
      )
      guard snap.query == query && snap.schema == "moonfind.watch.v1" else {
        fail("Wrong watch")
      }
      book_selection(snap).stringify()
    }
    "snapshot" => @fs.read_file(root + "/" + hash(query) + ".json").text()
    "search" => refresh("", query, true, true)
    "watch" | "follow" => {
      @fs.mkdir(root, recursive=true, allow_exist=true, permission=0o700)
      if mode == "watch" {
        return refresh(root, query, false, true)
      }
      for ;; {
        let body = refresh(root, query, false, false) catch {
          _ => "{\"error\":\"refresh_failed\"}"
        }
        println(body)
        @async.sleep(21600000)
      }
    }
    _ => fail("Unknown watch mode")
  }
}

///|
/// The Book consumes leads rather than an unfiltered provider page.
/// Preserve the raw watch for audit and for the existing daily brief.
fn book_selection(snapshot : Snapshot) -> Json {
  let terms = Set::from_array(
    snapshot.query
    .to_lower()
    .split(" ")
    .filter(t => t.length() >= 2)
    .map(t => t.to_owned())
    .collect(),
  )
  let seen = Set([])
  let accepted = Set([])
  let records : Array[Hit] = []
  for item in snapshot.records {
    let title = clean(item.title).to_lower()
    if seen.contains(title) {
      continue
    }
    let searchable = title + " " + item.summary.to_lower()
    let mut matches = 0
    for term in terms {
      if searchable.contains(term) {
        matches += 1
      }
    }
    if matches < terms.length().min(2).max(1) ||
      !terms.iter().any(t => title.contains(t)) {
      continue
    }
    records.push(item)
    seen.insert(title)
    accepted.insert(item.key)
  }
  let selected : Snapshot = {
    ..snapshot,
    records,
    added: snapshot.added.filter(k => accepted.contains(k)),
    changed: snapshot.changed.filter(k => accepted.contains(k)),
  }
  guard ToJson::to_json(selected) is Object(fields) else {
    abort("Snapshot must encode to an object")
  }
  fields["selection"] = Json::string("book-terms.v1")
  fields["omitted"] = ToJson::to_json(
    snapshot.records.length() - records.length(),
  )
  Json::object(fields)
}
