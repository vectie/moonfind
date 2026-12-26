///|
/// Preserve raw field names and metadata for new decoders. Existing search
/// forms are also available as pre-bound public GET observations.
fn method_surface(p : Publication, raw : String) -> Array[String] {
  let rows = p.links
    .filter(l => l.1.contains("GET"))
    .map(l => l.1 + " \"" + l.0 + "\"")
  if p.format == "HTML" {
    let mut skip = false
    for part in without_comments(raw).split("<") {
      guard part.find(">") is Some(i) else { continue }
      let tag = part[:i].to_owned().to_lower()
      if tag.has_prefix("script") || tag.has_prefix("style") {
        skip = true
      }
      if tag == "/script" || tag == "/style" {
        skip = false
      }
      if !skip &&
        !tag.has_prefix("/") &&
        tag.contains("=") &&
        !tag.has_prefix("input") &&
        !tag.has_prefix("form") &&
        !tag.has_prefix("button") &&
        !tag.has_prefix("meta") &&
        i < 960 &&
        rows.length() < 450 {
        rows.push("<" + part[:part.length().min(i + 100)].to_owned())
      }
    }
  } else if p.format == "JSON" {
    for item in raw.split(",") {
      if item.length() < 1000 && rows.length() < 450 {
        rows.push(item.to_owned())
      }
    }
  }
  rows
}

///|
/// A program can discover a previously unknown field or publisher. It cannot
/// synthesize a destination, transmit hidden values or submit a form.
fn method_link(p : Publication, line : String, value : String) -> String? {
  if p.links.any(l => l.0 == value && l.1.contains("GET")) {
    return Some(value)
  }
  guard value.length() is (2..<=650) &&
    (line.contains("\"" + value + "\"") || line.contains("'" + value + "'")) &&
    (
      value.has_prefix("/") ||
      value.has_prefix("https://") ||
      (!value.contains(":") && value.contains("."))
    ) &&
    !value.has_prefix("//") &&
    !value.contains("%") else {
    return None
  }
  let path = value.to_lower()
  if [
      "logout", "delete", "unsubscribe", "token", "password", "callback", ".js?",
      ".css?", "login",
    ].any(s => path.contains(s)) ||
    [
      ".js", ".css", ".gif", ".png", ".ico", ".jpg", ".jpeg", ".svg", ".woff", ".mp4",
    ].any(s => path.has_suffix(s)) {
    return None
  }
  if value.has_prefix("https://") && host_of(value) != host_of(p.url) {
    let dest = if value[8:].contains("/") { value } else { value + "/" }
    let peer = host_of(dest)
    guard !peer.is_empty() &&
      !dest.contains("?") &&
      !peer.has_suffix(".local") &&
      !peer.has_suffix(".internal") else {
      return None
    }
    return Some(dest)
  }
  publisher_link(p.url, value, files=true)
}

///|
priv struct MethodPage {
  source : Publication
  surface : Array[String]
}

///|
/// A newly discovered institution can come from a field that the original
/// anchor parser never saw. Reopen its actual citation before reusing it.
async fn method_references(
  root : String,
  catalog : Array[Nomination],
  hosts : Set[String],
) -> Unit {
  for r in known(root + "/origins/methods/references") {
    guard r
      is {
        "epoch": String(day),
        "via": String(parent),
        "digest": String(hash),
        "entry": String(url),
        ..
      } &&
      valid_date(day) &&
      is_digest(hash) &&
      !host_of(parent).is_empty() else {
      continue
    }
    let host = host_of(url)
    guard !host.is_empty() && !hosts.contains(host) && host != host_of(parent) else {
      continue
    }
    let feed = reader(parent)
    let key = feed.prefix + day + "/" + digest(parent + " published")
    let raw = feed.capture(root + "/origins/pages", key, true, _ => {
      fail("offline")
    }) catch {
      _ => continue
    }
    guard digest(raw) == hash else { continue }
    let p = publication(parent, raw, [])
    let short = url.strip_suffix("/").unwrap_or(url[:]).to_owned()
    if method_surface(p, raw).any(s => {
        method_link(p, s, url) == Some(url) ||
        method_link(p, s, short) == Some(url)
      }) {
      hosts.insert(host)
      catalog.push({
        host,
        entry: url,
        via: parent,
        digest: hash,
        page: 1,
        label: host_of(parent) + " → " + p.title,
      })
    }
  }
}

///|
async fn method_open(
  url : String,
  words : Array[String],
  read : async (String) -> String,
) -> MethodPage {
  let raw = read(url)
  let source = publication(url, raw, words)
  { source, surface: method_surface(source, raw), }
}

///|
async fn method_web(
  seeds : Array[(Nomination, MethodPage)],
  temp : String,
  dir : String,
  terms : Array[String],
  seen : Set[String],
  sites : Array[Nomination],
  traces : Array[Json],
  read : async (String) -> String,
) -> Array[Material] {
  let docs = []
  let queued = Set::from_array(seeds.map(s => s.0.entry))
  let queue : Array[(Nomination, MethodPage?, Int32)] = seeds.map(s => {
    (s.0, Some(s.1), 0)
  })
  let mut cursor = 0
  while cursor < queue.length() && cursor < 12 {
    let (site, original, depth) = queue[cursor]
    cursor += 1
    let url = site.entry
    if !sites.any(s => s.host == site.host) {
      sites.push(site)
    }
    let page = match original {
      Some(body) => body
      None =>
        method_open(url, terms, read) catch {
          e => {
            traces.push(publisher_failure(url, site.via, e.to_string()))
            continue
          }
        }
    }
    let p = page.source
    let interfaces = []
    if depth < 3 && queue.length() < 12 {
      let picks = method_run(temp, "interface", page.surface, terms)
      for (i, value) in picks {
        guard method_link(p, page.surface[i], value) is Some(next) &&
          !queued.contains(next) else {
          continue
        }
        queued.insert(next)
        queue.push(
          (
            {
              host: host_of(next),
              entry: next,
              label: "方法发现",
              via: url,
              digest: p.hash,
              page: 1,
            },
            None,
            depth + 1,
          ),
        )
        interfaces.push(next)
        if interfaces.length() >= 4 || queue.length() >= 12 {
          break
        }
      }
    }
    let ids = []
    let key = p.hash + ":1"
    if !seen.contains(key) {
      let rows = p.rows[:p.rows.length().min(400)].to_owned()
      for (id, _) in method_run(temp, "text", rows, terms) {
        if !ids.contains(id) && ids.length() < 10 {
          ids.push(id)
        }
      }
    }
    let text = publication_windows(p.rows, ids, Set([])).join("\n")
    if !text.is_blank() {
      put_reader(dir + "/readings", p.hash, Json(p.rows).stringify())
      seen.insert(key)
      docs.push(Material::{
        kind: "发布机构原文",
        url,
        title: p.title,
        issuer: site.host,
        date: "",
        code: "web-" + site.host,
        hash: p.hash,
        page: 1,
        text,
      })
    }
    traces.push({
      "url": url,
      "parent": site.via,
      "label": if depth == 0 {
        "入口"
      } else {
        "方法 GET"
      },
      "format": p.format,
      "title": p.title,
      "digest": p.hash,
      "interfaces": interfaces,
      "indices": ids,
      "returned": !text.is_blank(),
      "textDigest": digest(Json(p.rows).stringify()),
    })
  }
  docs
}
