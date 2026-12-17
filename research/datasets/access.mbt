///|
/// Resolve a single record under a pinned scope and snapshot.
/// ```moonbit nocheck
/// fn source(d : @datasets.Dataset) -> @datasets.Row raise {
///   d.lookup("D1")
/// }
/// ```
pub fn Dataset::lookup(self : Dataset, id : String) -> Row raise {
  ignore(self.version())
  guard self.records.search_by(r => r.id == id) is Some(i) else {
    fail("Unknown record")
  }
  self.records[i]
}

///|
/// Query all interfaces with "*" or one registered name. Rank literal
/// phrases independently of provider order, then use stable date/id ties.
/// ```moonbit nocheck
/// fn search(d : @datasets.Dataset) -> Json raise {
///   d.search("*", "energy", 10)
/// }
/// ```
pub fn Dataset::search(
  self : Dataset,
  feed : String,
  query : String,
  limit : Int32,
) -> Json raise {
  let version = self.version()
  let target = self.feeds.search_by(f => f.name == feed)
  guard (feed == "*" || target is Some(_)) &&
    limit is (1..<=100) &&
    query.trim().length() > 0 &&
    query.length() <= 512 else {
    fail("Invalid dataset query")
  }
  let terms = Set([])
  for part in query.split(" ") {
    let t = part.trim().to_owned()
    if !t.is_empty() {
      terms.insert(t)
    }
  }
  guard terms.length() <= 64 else { fail("Too many terms") }
  let ranked : Array[(Int32, Row)] = []
  for r in self.records {
    if target is Some(i) && r.kind != self.feeds[i].kind {
      continue
    }
    let mut score = 0
    for t in terms {
      if r.title.contains(t) {
        score += 3
      }
      if r.excerpt.contains(t) {
        score += 1
      }
    }
    if score > 0 {
      ranked.push((score, r))
    }
  }
  ranked.sort_by((a, b) => {
    if a.0 != b.0 {
      b.0 - a.0
    } else if a.1.published_on != b.1.published_on {
      b.1.published_on.compare(a.1.published_on)
    } else {
      a.1.id.compare(b.1.id)
    }
  })
  let hits = ranked[:limit.min(ranked.length())].to_owned().map(p => p.1)
  {
    "contract": "moonfind.search.v1",
    "version": version,
    "as_of": self.as_of,
    "scope": self.scope,
    "interface": feed,
    "query": query,
    "limit": limit,
    "total": ranked.length(),
    "matches": hits,
  }
}

///|
/// Store an immutable copy. Multiple consumers can pin the same digest.
/// ```moonbit nocheck
/// async fn store(d : @datasets.Dataset, path : String) -> String {
///   d.publish(path)
/// }
/// ```
pub async fn Dataset::publish(self : Dataset, root : String) -> String {
  let id = self.version()
  @fs.mkdir(root, recursive=true, permission=0o700, allow_exist=true)
  let path = root + "/" + id + ".json"
  if !@fs.exists(path) {
    let lock = @fs.open(
      path + ".lock",
      mode=ReadWrite,
      create_mode=OpenOrCreate,
      permission=0o600,
    )
    defer lock.close()
    guard lock.try_lock(Exclusive) else {
      fail("Dataset publication in progress")
    }
    if !@fs.exists(path) {
      @fs.write_file(
        path + ".part",
        ToJson::to_json(self).stringify(indent=2),
        permission=0o600,
      )
      @fs.rename(path + ".part", path, replace=false)
    }
  }
  ignore(load(root, id))
  id
}

///|
/// Reopen by digest only. Check both typed representation and content.
/// ```moonbit nocheck
/// async fn read(path : String, v : String) -> Json {
///   @datasets.load(path, v).catalog()
/// }
/// ```
pub async fn load(root : String, id : String) -> Dataset {
  guard is_digest(id) else { fail("Invalid dataset version") }
  let j = @json.parse(
    @fs.read_file(root + "/" + id + ".json").text(),
    reject_duplicate_keys=true,
  )
  let data : Dataset = @json.from_json(j)
  guard ToJson::to_json(data) == j && data.version() == id else {
    fail("Dataset identity mismatch")
  }
  data
}

///|
/// Discover stored interfaces and pinned versions. Ignore staging files.
/// ```moonbit nocheck
/// let catalogs = @datasets.inventory("/private/data")
/// ```
pub async fn inventory(root : String) -> Array[Json] {
  let result = []
  for filename in @fs.readdir(root, sort=true) {
    if filename.strip_suffix(".json") is Some(id) && is_digest(id.to_owned()) {
      result.push(load(root, id.to_owned()).catalog())
    }
  }
  result
}

///|
/// Compare two snapshots of the same publication stream by stable record
/// identity. Absence from a rolling sample is not a withdrawal.
/// ```moonbit nocheck
/// let diff = newer.changes(earlier)
/// ```
pub fn Dataset::changes(self : Dataset, earlier : Dataset) -> Json raise {
  let before = earlier.version()
  let after = self.version()
  guard earlier.name == self.name &&
    earlier.scope == self.scope &&
    earlier.as_of <= self.as_of &&
    ToJson::to_json(earlier.feeds) == ToJson::to_json(self.feeds) else {
    fail("Incompatible stream, interface revision or cutoff")
  }
  let old : Map[String, Row] = Map([])
  for r in earlier.records {
    old[r.id] = r
  }
  let added = []
  let updated = []
  let missing = []
  for r in self.records {
    if old.get(r.id) is Some(prev) {
      if ToJson::to_json(prev) != ToJson::to_json(r) {
        updated.push(r.id)
      }
      old.remove(r.id)
    } else {
      added.push(r.id)
    }
  }
  for r in earlier.records {
    if old.contains(r.id) {
      missing.push(r.id)
    }
  }
  {
    "contract": "moonfind.dataset-diff.v1",
    "before": before,
    "after": after,
    "added": added,
    "changed": updated,
    "missing_from_sample": missing,
  }
}
