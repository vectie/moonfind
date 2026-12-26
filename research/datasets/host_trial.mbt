///|
/// Both arms start from the same frozen library, method, queue and exclusion
/// set. A successful control read stays available even when a patch fails.
/// Reviewers only see the union, with no arm labels or duplicate physical pages.
async fn driver_trial(
  temp : String,
  dir : String,
  study : DriverStudy,
  engine : ResearchMethod,
  q : Request,
  input : CollectionInput,
  lib : Library,
  terms : Array[String],
  words : Array[String],
  seen : Set[String],
  docs : Array[Material],
  traces : Array[Json],
  failures : Array[String],
  history : Array[Json],
  author : async (String, String) -> Json,
  search : async (String, Array[Json]) -> Array[Material],
  download : async (Array[Material], Array[String]) -> Array[Volume],
) -> Json {
  let queue = method_terms(words, input.tried)
  let jobs = Set::from_array(terms + queue).to_array()
  let current = study.current
  let hash = driver_id(current)
  put_reader(
    study.base + "/versions",
    hash + ".json",
    Json(current).stringify(),
  )
  let candidate_dir = @fs.tmpdir(prefix="find-host")
  defer @fs.rmdir(candidate_dir, recursive=true)
  let candidate = if study.revise {
    driver_candidate(candidate_dir, dir, study, engine, jobs, history, author)
  } else {
    None
  }
  let before = seen.copy()
  if current != shipped_driver() {
    driver_build(temp, engine, current)
  }
  let control = method_files(
    temp,
    q,
    lib,
    terms,
    words,
    seen,
    traces,
    failures,
    search,
    download,
    queue~,
  )
  docs.append(control)
  let metrics = traces.last().unwrap()
  let mut proposed = Json::null()
  let mut observations = Json::null()
  let mut ran = false
  let challenge = []
  if candidate is Some(pg) {
    proposed = { "revision": driver_id(pg), "program": pg }
    let logs = []
    try {
      let pages = method_files(
        candidate_dir,
        q,
        lib,
        terms,
        words,
        before,
        logs,
        failures,
        search,
        download,
        queue~,
      )
      observations = logs.last().unwrap()
      challenge.append(pages.map(collection_key))
      for m in pages {
        if !seen.contains(collection_key(m)) {
          seen.insert(collection_key(m))
          docs.push(m)
        }
      }
      ran = true
    } catch {
      e =>
        history.push({
          "action": "实跑宿主",
          "accepted": false,
          "error": reader_failure(e.to_string()),
        })
    }
    traces.append(logs)
  }
  {
    "parent": hash,
    "current": current,
    "candidate": proposed,
    "planned": study.revise,
    "executed": ran,
    "engine": digest(Json(engine).stringify()),
    "queue": jobs,
    "control": metrics,
    "trial": observations,
    "controlPages": control.map(collection_key),
    "trialPages": challenge,
  }
}
