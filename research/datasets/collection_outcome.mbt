///|
/// Only the caller can review claims in context. Score the reviewed changes
/// against both prior knowledge and the parallel, unmodified research lanes.
#derive(FromJson)
priv struct CollectionReview {
  session : String
  targets : Array[Int32]
  baseline : Array[(Int32, String)]
  shared : Array[String]
  reviewed : Array[(Int32, String, String, String)]
}

///|
fn knowledge_gain(packet : Json, review : CollectionReview) -> Json raise {
  guard packet
    is {
      "inspection": {
        "session": String(id),
        "route": String(route),
        "pages": Array(pages),
        "coverage": Array(coverage),
        ..
      },
      ..
    } &&
    id == review.session &&
    coverage.length() == review.targets.length() else {
    fail("Review must match the original research request")
  }
  let known = Set::from_array(review.baseline)
  let answered = Set::from_array(review.baseline.map(k => k.0))
  let fields = Set([])
  let archive = match packet {
    { "inspection": { "archivePages": Array(a), .. }, .. } => Some(a)
    _ => None
  }
  let stored = Set([])
  let first = Set([])
  let candidates = Set([])
  let disputes = Set([])
  let mut shared = 0
  let mut repeats = 0
  let credit : Map[String, Array[(Int32, String)]] = Map([])
  for (row, field, page, kind) in review.reviewed {
    guard pages.contains(Json(page)) else { fail("Unreturned page in review") }
    let key = (row, field)
    if review.shared.contains(page) {
      shared += 1
    } else if kind == "candidate" {
      candidates.insert(page)
    } else if kind == "dispute" {
      disputes.insert(row)
    } else if kind != "fact" || row < 0 || field.is_blank() {
      fail("Invalid reviewed observation")
    } else if fields.contains(key) || known.contains(key) {
      repeats += 1
    } else {
      fields.insert(key)
      if credit.get(page) is Some(keys) {
        keys.push(key)
      } else {
        credit[page] = [key]
      }
      if archive is Some(old) && old.contains(Json(page)) {
        stored.insert(key)
      }
      if !answered.contains(row) && review.targets.contains(row) {
        first.insert(row)
      }
    }
  }
  let result : Json = {
    "route": route,
    "newRows": first.to_array(),
    "newFields": fields.to_array(),
    "archiveFields": if archive is Some(_) {
      Json(stored.to_array())
    } else {
      Json::null()
    },
    "archivePages": if archive is Some(a) {
      Json(a.length())
    } else {
      Json::null()
    },
    "candidatePages": candidates.length(),
    "disputedRows": disputes.length(),
    "repeated": repeats,
    "shared": shared,
    "verdict": if !fields.is_empty() {
      "新增证据"
    } else if !candidates.is_empty() || !disputes.is_empty() {
      "仅有待查线索"
    } else {
      "未补齐字段"
    },
  }
  if packet
    is {
      "inspection": { "publishers": Array(sites), .. },
      "trials": Array(reads),
      ..
    } &&
    result is Object(o) {
    let docs = collection_notices(packet, "", Set([]))
    let scores : Array[Json] = []
    for site in sites {
      guard site is { "host": String(host), .. } else { continue }
      let attempts = reads.filter(r => {
        r is { "url": String(url), .. } && host_of(url) == host
      })
      let sent = docs.filter(m => host_of(m.url) == host)
      let added = sent
        .map(m => credit.get(collection_key(m)).unwrap_or([]))
        .flatten()
      scores.push({
        "host": host,
        "reads": attempts.length(),
        "failed": attempts.filter(t => t is { "failure": _, .. }).length(),
        "pages": sent.length(),
        "newFields": added,
      })
    }
    o["sources"] = Json(scores)
  }
  if packet
    is {
      "inspection": {
        "host": Object(_) as trial,
        "method": { "revision": String(rev), .. },
        ..
      },
      ..
    } &&
    result is Object(data) {
    guard trial is { "engine": String(engine), .. } && engine == rev else {
      fail("Host experiment changed the method")
    }
    data["host"] = driver_verdict(trial, review, fields, pages)
  }
  result
}

///|
async fn collection_outcome(
  root : String,
  query : Json,
  offline : Bool,
) -> Json {
  let review : CollectionReview = @json.from_json(query)
  guard is_digest(review.session) else { fail("Invalid collection session") }
  let dir = root + "/origins/collections/" + review.session
  let raw = @fs.read_file(dir + "/packet.json").text()
  guard digest(raw) == @fs.read_file(dir + "/packet.json.sha256").text() else {
    fail("Invalid collection packet")
  }
  let packet = @json.parse(raw)
  let outcome = knowledge_gain(packet, review)
  if !offline {
    let request = @json.parse(@fs.read_file(dir + "/request.json").text())
    guard request is { "subject": String(subject), .. } else {
      fail("Missing collection subject")
    }
    if request is { "targetIds": ids, .. } && ids != Json(review.targets) {
      fail("Review changed the ordered targets")
    }
    if outcome is { "host": _, .. } && @fs.exists(dir + "/outcome.json") {
      guard @json.parse(@fs.read_file(dir + "/outcome.json").text()) == outcome else {
        fail("Host review already completed")
      }
      return outcome
    }
    let program = match packet {
      { "inspection": { "method": { "revision": v, .. }, .. }, .. } => v
      { "inspection": { "adapter": { "revision": v, .. }, .. }, .. } => v
      { "collector": { "revision": v, .. }, .. } => v
      _ => Json::null()
    }
    let context = match packet {
      { "inspection": Object(summary), .. } =>
        (
          {
            "gap": summary.get("diagnosis").unwrap_or(Json::null()),
            "queries": summary.get("search").unwrap_or(Json::null()),
            "provider": match summary.get("adapter") {
              Some({ "provider": String(p), .. }) => p
              _ => ""
            },
          } : Json)
      _ => Json::null()
    }
    // Let the next planner see why an apparently productive query may have
    // failed. A few uncredited windows suffice, never the entire archive.
    let misses = []
    let reviewed = Set::from_array(review.reviewed.map(row => row.2))
    let seen = Set([])
    for m in collection_notices(packet, "", reviewed) {
      if !seen.contains(m.hash) {
        seen.insert(m.hash)
        misses.push((m.issuer, m.title, study_preview(m, [])))
        if misses.length() == 4 {
          break
        }
      }
    }
    let key = digest(subject)
    let notes = root + "/origins/collections/outcomes"
    let latest = @json.parse(@fs.read_file(notes + "/" + key + ".json").text()) catch {
      _ => Json::null()
    }
    let before = if packet
      is { "inspection": { "zeroStreak": Number(n, ..), .. }, .. } {
      n.to_int()
    } else if latest is { "session": String(id), "before": Number(n, ..), .. } &&
      id == review.session {
      n.to_int()
    } else {
      method_streak({
        "lastExperiment": latest,
        "prior": if request is { "feedback": v, .. } {
          v
        } else {
          Json::null()
        },
      })
    }
    let gained = outcome is { "newFields": Array(fields), .. } &&
      !fields.is_empty()
    let note : Json = {
      "session": review.session,
      "before": before,
      "zeroStreak": if gained {
        0
      } else {
        before + 1
      },
      "context": context,
      "revision": program,
      "outcome": outcome,
      "uncreditedSamples": misses,
    }
    if packet
      is {
        "inspection": {
          "route": "改进研究方法",
          "method": runner,
          "change": change,
          ..
        },
        "history": Array(attempts),
        "trials": Array(runs),
        ..
      } {
      if note is Object(data) {
        data["method"] = {
          "change": change,
          "attempts": attempts,
          "results": runs.filter(t => {
            t is { "indexed": _, .. } ||
            t is { "query": _, .. } ||
            t is { "failure": _, .. }
          }),
        }
      }
      let base = root + "/origins/methods"
      if packet is { "inspection": { "host": Object(_) as trial, .. }, .. } &&
        outcome is { "host": verdict, .. } &&
        note is Object(data) {
        driver_apply(root, key, review.session, trial, verdict)
        data["host"] = { "experiment": trial, "verdict": verdict }
      }
      if gained &&
        runner
        is { "revision": String(id), "verified": true, "program": body, .. } &&
        method_version(base, id) is Some(pg) &&
        Json(pg) == body {
        put_reader(base + "/reviewed", key, id)
      }
    } else if outcome is { "sources": Array(sites), .. } {
      // A working draft is available for revision immediately. Only a
      // reviewed gain makes it the preferred version for future reuse.
      if outcome is { "newFields": Array(added), .. } &&
        !added.is_empty() &&
        program is String(id) &&
        is_digest(id) {
        let base = root + "/origins/publishers"
        let tested = load_reader(base + "/versions", id)
        if packet is { "collector": { "program": body, .. }, .. } &&
          Json(tested) == body {
          put_reader(base + "/reviewed", digest(subject), id)
        }
      }
      let table = root + "/origins/publishers/scores/" + digest(subject)
      for site in sites {
        if site is { "host": String(host), .. } {
          let score : Json = {
            "site": site,
            "revision": program,
            "session": review.session,
          }
          put_reader(table, digest(host) + ".json", score.stringify())
        }
      }
    }
    put_reader(notes, review.session + ".part", note.stringify())
    @fs.rename(
      notes + "/" + review.session + ".part",
      notes + "/" + key + ".json",
      replace=true,
    )
    put_reader(dir, "outcome.json", outcome.stringify())
  }
  outcome
}

///|
async fn last_experiment(root : String, q : Request) -> Json {
  let file = root +
    "/origins/collections/outcomes/" +
    digest(q.subject) +
    ".json"
  if @fs.exists(file) {
    @json.parse(@fs.read_file(file).text())
  } else {
    Json::null()
  }
}
