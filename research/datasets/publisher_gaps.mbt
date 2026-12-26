///|
/// A receipt can be useful even with zero field gain. Compare what the
/// reviewer actually saw to the original public rows, across prior runs.
/// Reuse only destinations already present in checksummed captures.
async fn publisher_gaps(
  root : String,
  scores : Array[Json],
  catalog : Array[Nomination],
  terms : Array[String],
  shown : Map[String, Set[String]],
) -> Array[Json] {
  let scanned = Set([])
  let urls = Set([])
  let examples : Array[Json] = []
  let prior = Set([])
  let batches = []
  let viewed : Map[String, Set[Int32]] = Map([])
  for score in scores {
    guard score is { "session": String(id), .. } &&
      is_digest(id) &&
      !scanned.contains(id) else {
      continue
    }
    scanned.insert(id)
    let dir = root + "/origins/collections/" + id
    let file = dir + "/packet.json"
    if !@fs.exists(file + ".sha256") || !@fs.exists(file) {
      continue
    }
    let raw = @fs.read_file(file).text()
    guard digest(raw) == @fs.read_file(file + ".sha256").text() &&
      @json.parse(raw)
      is ({
        "inspection": { "epoch": String(epoch), .. },
        "trials": Array(trials),
        ..
      } as packet) &&
      valid_date(epoch) else {
      continue
    }
    for m in collection_notices(packet, "", Set([])) {
      let lines = shown.get(m.hash).unwrap_or(Set([]))
      for line in m.text.split("\n") {
        lines.insert(line.to_owned())
      }
      shown[m.hash] = lines
    }
    for trial in trials {
      if trial
        is {
          "digest": String(hash),
          "indices": Array(ids),
          "returned": true,
          ..
        } {
        let used = viewed.get(hash).unwrap_or(Set([]))
        for n in ids {
          if n is Number(x, ..) {
            used.insert(x.to_int())
          }
        }
        viewed[hash] = used
      }
    }
    batches.push((epoch, trials))
  }
  // A single page can have more than one reading. Gather them all before
  // sampling, independently of filesystem order or which site was credited.
  for (epoch, trials) in batches {
    for trial in trials {
      guard trial
        is {
          "url": String(url),
          "digest": String(hash),
          "title": String(title),
          "format": String(_),
          ..
        } &&
        is_digest(hash) &&
        !urls.contains(url) &&
        !host_of(url).is_empty() else {
        continue
      }
      urls.insert(url)
      let feed = reader(url)
      let key = feed.prefix + epoch + "/" + digest(url + " published")
      let body = feed.capture(root + "/origins/pages", key, true, _ => {
        fail("offline")
      }) catch {
        _ => continue
      }
      if digest(body) != hash {
        continue
      }
      let p = publication(url, body, terms)
      let used = shown.get(hash).unwrap_or(Set([]))
      if viewed.get(hash) is Some(selected) {
        for n in selected {
          if p.rows.get(n) is Some(line) {
            used.insert(redact_numbers(line))
          }
        }
        shown[hash] = used
      }
      let rows = p.rows.filter(s => !used.contains(s) && !prior.contains(s))
      let sample = reader_sample(rows, terms, prior)
      if sample.is_empty() || examples.length() >= 24 {
        continue
      }
      let index = catalog.length()
      catalog.push({
        host: host_of(url),
        entry: url,
        label: "复读 · " + title,
        via: url,
        digest: hash,
        page: 1,
      })
      examples.push({
        "id": index,
        "title": title,
        "read": used.length(),
        "total": p.rows.length(),
        "unseen": sample[:sample.length().min(4)].to_owned(),
      })
    }
  }
  examples
}

///|
/// Use the independent reader's requested context, within the physical
/// response. A short label and its value often occupy different rows.
fn publication_context(
  rows : Array[String],
  picks : Array[Int32],
  radius : Int32,
) -> Array[Int32] {
  let indices = Set([])
  for i in picks {
    let mut size = rows[i].length()
    indices.insert(i)
    for j in 1..<=radius {
      if i - j < 0 || size + rows[i - j].length() > 430 {
        break
      }
      size += rows[i - j].length()
      indices.insert(i - j)
    }
    for j in 1..<=radius {
      if i + j >= rows.length() || size + rows[i + j].length() > 430 {
        break
      }
      size += rows[i + j].length()
      indices.insert(i + j)
    }
  }
  let out = indices.to_array()
  out.sort()
  out
}

///|
/// Keep neighboring lines in order if a program selected them together.
/// A new selection of old lines cannot count as a new passage.
fn publication_windows(
  rows : Array[String],
  selected : Array[Int32],
  shown : Set[String],
) -> Array[String] {
  let groups : Array[String] = []
  let mut previous = -2
  let mut fresh = false
  let mut text = ""
  for i in selected {
    if previous + 1 != i || text.length() + rows[i].length() > 600 {
      if fresh {
        groups.push(text)
      }
      text = ""
      fresh = false
    }
    let line = redact_numbers(rows[i])
    if !shown.contains(line) {
      fresh = true
    }
    text = if text.is_empty() { line } else { text + " " + line }
    previous = i
  }
  if fresh {
    groups.push(text)
  }
  groups
}
