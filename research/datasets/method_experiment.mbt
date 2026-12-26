///|
async fn method_version(base : String, id : String) -> ResearchMethod? {
  guard is_digest(id) else { return None }
  let raw = @fs.read_file(base + "/versions/" + id + ".json").text() catch {
    _ => return None
  }
  guard digest(raw) == id else { return None }
  Some(@json.from_json(@json.parse(raw)))
}

///|
async fn method_experiment(
  root : String,
  day : String,
  session : String,
  q : Request,
  input : CollectionInput,
  lib : Library,
  feedback : Json,
  author : async (String, String) -> Json,
  read : async (String) -> String,
  search : async (String, Array[Json]) -> Array[Material],
  download : async (Array[Material], Array[String]) -> Array[Volume],
) -> Json? {
  let base = root + "/origins/methods"
  let dir = root + "/origins/collections/" + session
  let subject = digest(q.subject)
  let n = method_streak(feedback)
  let best = @fs.read_file(base + "/reviewed/" + subject).text() catch {
    _ => ""
  }
  let preferred = method_version(base, best)
  let mut draft = @fs.read_file(base + "/drafts/" + subject).text() catch {
    _ => ""
  }
  // A runtime failure can follow a successful compilation. Keep its code
  // available to the developer without treating it as a reviewed method.
  if feedback
    is {
      "lastExperiment": { "method": { "attempts": Array(history), .. }, .. },
      ..
    } {
    for h in history.rev() {
      if h is { "action": "宿主试跑", .. } {
        continue
      }
      if h is { "accepted": true, "revision": String(id), .. } && is_digest(id) {
        draft = id
        break
      }
    }
  }
  let last = method_version(base, draft)
  // A stalled cold start can still have executable drafts. The method is
  // held constant across the pair, never promoted for passing a build.
  let frozen = if preferred is Some(_) || n < 2 { preferred } else { last }
  let study = driver_study(root, dir, q, input, feedback, frozen, author)
  if study is None &&
    n < 2 &&
    (preferred is None || (n > 0 && !(feedback is { "hostTrials": true, .. }))) {
    return None
  }
  let catalog = publisher_catalog(root, day, lib.volumes)
  let plan = if study is Some(experiment) {
    experiment.plan
  } else {
    author(
      dir + "/method-plan",
      method_decision(
        q,
        input,
        feedback,
        n,
        catalog,
        if last is Some(pg) {
          Json(pg)
        } else {
          Json::null()
        },
        best,
      ),
    )
  }
  put_reader(dir, "method-plan.json", plan.stringify())
  let reuse = study is Some(_) ||
    (plan is { "action": "复用", .. } && preferred is Some(_))
  let old = if reuse { frozen } else { last }
  let probes = if plan is { "probes": Array(values), .. } {
    method_terms([ for v in values if v is String(s) => s ], [])
  } else {
    []
  }
  let hints = probes[:probes.length().min(12)].to_owned()
  let goals = q.terms.mapi((i, s) => s + " " + input.context[i])
  let clues = interleave(
    collection_pool(lib.volumes, q.terms, input.context, Set([])),
    36,
  )
  let inputs = hints + goals + clues.map(m => m.issuer + " " + m.text)
  let failures = []
  let traces = []
  let seeds = []
  let choices = publisher_choices(plan, catalog)
  for c in choices[:choices.length().min(4)] {
    let page = method_open(c.entry, hints + q.terms, read) catch {
      e => {
        traces.push(publisher_failure(c.entry, "", e.to_string()))
        failures.push(c.entry)
        continue
      }
    }
    seeds.push((c, page))
    if seeds.length() == 2 {
      break
    }
  }
  let task : Json = {
    "goal": q.topic,
    "plan": plan,
    "tried": input.tried,
    "lastReview": if feedback
      is { "lastExperiment": { "method": { "results": report, .. }, .. }, .. } {
      report
    } else {
      Json::null()
    },
    "source": hints + goals + clues[:clues.length().min(6)].map(m => m.text),
    "interface": seeds.map(s => {
      let lines = s.1.surface
      (s.0.host, s.1.source.format, lines[:lines.length().min(20)].to_owned())
    }),
  }
  let temp = @fs.tmpdir(prefix="find-method")
  defer @fs.rmdir(temp, recursive=true)
  let history = []
  let proposal = method_draft(
    temp,
    dir,
    task,
    old,
    preferred,
    reuse,
    inputs,
    input.tried,
    seeds,
    history,
    author,
    allow_empty=study is Some(_),
  )
  let sites : Array[Nomination] = []
  let seen = Set::from_array(input.seen)
  let docs = []
  let mut program = Json::null()
  let mut host = Json::null()
  let mut terms = []
  if proposal is Some((pg, keywords, action)) {
    let raw = Json(pg).stringify()
    let id = digest(raw)
    terms = keywords
    put_reader(base + "/versions", id + ".json", raw)
    let words = keywords + hints + q.terms
    try {
      docs.append(
        method_web(seeds, temp, dir, words, seen, sites, traces, read),
      )
      for site in sites {
        if site.label == "方法发现" &&
          site.host != host_of(site.via) &&
          traces.any(t => {
            t is { "url": String(u), "format": _, .. } && u == site.entry
          }) {
          let reference : Json = {
            "epoch": day,
            "entry": site.entry,
            "via": site.via,
            "digest": site.digest,
          }
          put_reader(
            base + "/references",
            digest(site.entry) + ".json",
            reference.stringify(),
          )
        }
      }
      for t in traces {
        if t is { "failure": _, "url": String(url), .. } &&
          !failures.contains(url) {
          failures.push(url)
        }
      }
      let runtime = if study is Some(_) && frozen == Some(pg) {
        study
      } else if feedback is { "hostTrials": true, .. } &&
        @fs.exists(root + "/origins/hosts/reviewed/" + subject) {
        let host_root = root + "/origins/hosts"
        Some(DriverStudy::{
          base: host_root,
          current: driver_current(host_root, subject),
          plan,
          revise: false,
          prior: Json::null(),
        })
      } else {
        None
      }
      if runtime is Some(experiment) {
        host = driver_trial(
          temp, dir, experiment, pg, q, input, lib, keywords, words, seen, docs,
          traces, failures, history, author, search, download,
        )
        terms = Set::from_array(
          [
            for t in traces if t is { "query": String(s), .. } => s
          ],
        ).to_array()
      } else {
        docs.append(
          method_files(
            temp, q, lib, keywords, words, seen, traces, failures, search, download,
          ),
        )
      }
      program = {
        "revision": id,
        "program": pg,
        "verified": true,
        "language": "MoonBit",
        "action": action,
        "passed": pg.tests.length(),
      }
      put_reader(base + "/drafts", subject, id)
    } catch {
      e => {
        history.push({
          "action": "实跑方法",
          "error": reader_failure(e.to_string()),
          "accepted": false,
        })
        docs.clear()
        for trial in traces {
          if trial is Object(t) && t.get("returned") == Some(Json(true)) {
            t["returned"] = Json(false)
          }
        }
      }
    }
  }
  if program is Null {
    failures.push("研究方法未通过")
  }
  let archived = Set::from_array(lib.volumes.map(v => v.source.hash))
  let packet : Json = {
    "index": "methods",
    "index_digest": lib.fingerprint,
    "matches": docs.length(),
    "documents": docs.map(collection_document),
    "attempts": traces.length(),
    "trials": traces,
    "history": history,
    "failures": failures,
    "inspection": {
      "session": session,
      "epoch": day,
      "route": "改进研究方法",
      "zeroStreak": n,
      "method": program,
      "host": host,
      "previousMethod": if reuse && preferred is Some(_) {
        best
      } else {
        draft
      },
      "publishers": sites,
      "originals": lib.volumes.length(),
      "archivePages": docs
      .filter(m => archived.contains(m.hash))
      .map(collection_key),
      "coverage": q.terms.map(s => {
        (0, docs.filter(m => m.text.contains(s)).length())
      }),
      "pages": docs.map(collection_key),
      "search": terms,
      "diagnosis": if plan is { "gap": String(s), .. } {
        s
      } else {
        ""
      },
      "change": if plan is { "change": String(s), .. } {
        s
      } else {
        ""
      },
      "goal": if plan is { "goal": String(s), .. } {
        s
      } else {
        ""
      },
    },
  }
  let raw = packet.stringify()
  put_reader(dir, "packet.json", raw)
  put_reader(dir, "packet.json.sha256", digest(raw))
  Some(packet)
}
