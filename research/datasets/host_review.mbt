///|
/// Compare by field, not by URL or hit count. The independent review can
/// support the same field on different pages of the two arms.
fn driver_verdict(
  trial : Json,
  review : CollectionReview,
  fields : Set[(Int32, String)],
  pages : Array[Json],
) -> Json raise {
  guard trial
    is {
      "parent": String(parent),
      "current": current,
      "planned": true
      | false,
      "executed": true
      | false,
      "candidate": candidate,
      "controlPages": Array(a),
      "trialPages": Array(b),
      ..
    } &&
    digest(current.stringify()) == parent &&
    (a + b).iter().all(p => pages.contains(p)) else {
    fail("Invalid host comparison")
  }
  let planned = trial is { "planned": true, .. }
  let ran = trial is { "executed": true, .. }
  let control = Set([])
  let proposal = Set([])
  for (r, f, page, kind) in review.reviewed {
    let key = (r, f)
    if kind != "fact" || review.shared.contains(page) || !fields.contains(key) {
      continue
    }
    if a.contains(Json(page)) {
      control.insert(key)
    }
    if b.contains(Json(page)) {
      proposal.insert(key)
    }
  }
  let added = proposal.to_array().filter(k => !control.contains(k))
  let lost = if ran {
    control.to_array().filter(k => !proposal.contains(k))
  } else {
    []
  }
  let keep = ran && added.length() > lost.length()
  let id = if candidate is { "revision": String(id), "program": pg, .. } {
    guard digest(pg.stringify()) == id && id != parent else {
      fail("Invalid host patch")
    }
    id
  } else {
    ""
  }
  guard (!ran || (planned && !id.is_empty())) && (ran || b.is_empty()) else {
    fail("No executed host comparison")
  }
  {
    "parent": parent,
    "candidate": id,
    "active": if keep {
      id
    } else {
      parent
    },
    "added": added,
    "lost": lost,
    "common": control.to_array().filter(k => proposal.contains(k)),
    "decision": if !planned {
      "沿用宿主"
    } else if !ran {
      "试跑失败"
    } else if keep {
      "保留修改"
    } else {
      "撤销修改"
    },
  }
}

///|
/// Never install an unreviewed build. A stale replay cannot undo a newer
/// decision, and an interrupted write can resume with the same revision.
async fn driver_apply(
  root : String,
  key : String,
  session : String,
  trial : Json,
  verdict : Json,
) -> Unit {
  guard verdict is { "parent": String(parent), "active": String(active), .. } else {
    fail("Missing host decision")
  }
  let base = root + "/origins/hosts"
  let current = driver_id(driver_current(base, key))
  guard current == parent || current == active else {
    fail("Host changed during review")
  }
  if active == parent {
    return
  }
  let pg = driver_version(base, active)
  guard trial is { "candidate": { "program": code, .. }, "executed": true, .. } &&
    Json(pg) == code else {
    fail("Unverified host release")
  }
  let path = base + "/reviewed"
  put_reader(path, session + ".part", active)
  @fs.rename(path + "/" + session + ".part", path + "/" + key, replace=true)
}
