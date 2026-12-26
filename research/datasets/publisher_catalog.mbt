///|
/// A candidate is a citation, not a statement that the site speaks for
/// the issuer. Only a published address or a prior capture can nominate it.
#derive(ToJson)
priv struct Nomination {
  host : String
  entry : String
  label : String
  via : String
  digest : String
  page : Int32
}

///|
fn disclosed_hosts(line : String) -> Array[String] {
  let text = line.to_lower()
  let hosts = []
  for prefix in ["https://", "http://", "www."] {
    let mut rest = text[:]
    while rest.split_once(prefix) is Some((before, tail)) {
      rest = tail
      if before.has_suffix("@") {
        continue
      }
      let mut n = 0
      for c in tail {
        if !(c is ('a'..<='z' | '0'..<='9' | '.' | '-')) {
          break
        }
        n += 1
      }
      let host = (if prefix == "www." { "www." } else { "" }) +
        tail[:n].to_owned()
      if hostname(host) &&
        host.split(".").to_array().last().unwrap().length() >= 2 &&
        !host.contains("..") &&
        !hosts.contains(host) &&
        !host.has_suffix(".local") &&
        !host.has_suffix(".internal") {
        hosts.push(host)
      }
    }
  }
  hosts
}

///|
fn published_addresses(books : Array[Volume]) -> Array[Nomination] {
  let found : Map[String, Nomination] = Map([])
  for book in books {
    let m = book.source
    if m.kind != "正文" {
      continue
    }
    for i, page in book.pages {
      if !page.contains("www.") &&
        !page.contains("://") &&
        !page.contains("WWW.") {
        continue
      }
      for row in page.split("\n") {
        if !row.contains("www.") &&
          !row.contains("://") &&
          !row.contains("WWW.") {
          continue
        }
        let direct = ["网址", "網站", "網址", "官网", "网站"].any(s => {
          row.contains(s)
        })
        for host in disclosed_hosts(row.to_owned()) {
          let label = m.issuer +
            (if direct { " · 网址" } else { " · 引用" })
          if found.get(host) is Some(old) &&
            (!direct || old.label.has_suffix("网址")) {
            continue
          }
          found[host] = {
            host,
            entry: "https://" + host + "/",
            label,
            via: m.url,
            digest: m.hash,
            page: i + 1,
          }
        }
      }
    }
  }
  let names = found.keys().to_array()
  found
  .values()
  .filter(n => {
    !names.any(h => {
      h.has_prefix(n.host + ".") ||
      (h.has_prefix(n.host) && h[n.host.length():].contains("."))
    })
  })
  .to_array()
}

///|
/// New publishers are reviewed as separate candidates on the next pass.
/// A reference is never automatically followed with the parent's trust.
fn outbound_citations(url : String, raw : String) -> Array[Nomination] {
  let out = []
  let seen = Set([host_of(url)])
  let mut skip = false
  for part in without_comments(raw).split("<") {
    guard part.find(">") is Some(i) else { continue }
    let tag = collapse(part[:i].to_owned())
    let low = tag.to_lower()
    if low.has_prefix("script") || low.has_prefix("style") {
      skip = true
    }
    if low == "/script" || low == "/style" {
      skip = false
    }
    guard !skip && low.has_prefix("a ") else { continue }
    let link = clean_link(attr_value(tag, "href"))
    let entry = if link.has_prefix("https://") && !link[8:].contains("/") {
      link + "/"
    } else {
      link
    }
    let host = host_of(entry)
    guard !host.is_empty() &&
      !seen.contains(host) &&
      !entry.contains("?") &&
      !entry.contains("%") &&
      !entry.to_lower().has_suffix(".pdf") else {
      continue
    }
    let name = collapse(part[i + 1:].to_owned())
    seen.insert(host)
    out.push(Nomination::{
      host,
      entry,
      via: url,
      digest: digest(raw),
      page: 1,
      label: host_of(url) + " → " + name[:name.length().min(38)].to_owned(),
    })
    if out.length() >= 32 {
      break
    }
  }
  out
}

///|
async fn publisher_citations(
  root : String,
  day : String,
  out : Array[Nomination],
  hosts : Set[String],
) -> Unit {
  // Reopen the original advertisement, never trust a saved list of URLs.
  let pointers = known(root + "/origins/publishers/references")
  for n in out {
    if !pointers.any(p => p is { "url": String(u), .. } && u == n.entry) {
      pointers.push({ "url": n.entry, "epoch": day, "hash": "" })
    }
  }
  for row in pointers {
    guard row
      is { "url": String(url), "epoch": String(day), "hash": String(hash), .. } &&
      !host_of(url).is_empty() &&
      valid_date(day) else {
      continue
    }
    let feed = reader(url)
    let key = feed.prefix + day + "/" + digest(url + " published")
    let raw = feed.capture(root + "/origins/pages", key, true, _ => {
      fail("offline")
    }) catch {
      _ => continue
    }
    if !hash.is_empty() && digest(raw) != hash {
      continue
    }
    for n in outbound_citations(url, raw) {
      if !hosts.contains(n.host) {
        hosts.insert(n.host)
        out.push(n)
      }
    }
  }
}

///|
async fn publisher_catalog(
  root : String,
  day : String,
  books : Array[Volume],
) -> Array[Nomination] {
  let out = published_addresses(books)
  let hosts = Set(out.map(c => c.host))
  if origins(root, "") is Array(records) {
    for r in records {
      guard r
        is {
          "url": String(url),
          "digest": String(hash),
          "title": String(title),
          "epoch": String(day),
          ..
        } &&
        is_digest(hash) &&
        valid_date(day) else {
        continue
      }
      let host = host_of(url)
      if host.is_empty() || hosts.contains(host) {
        continue
      }
      // Only reuse an origin if there is a capture, not an unvisited link.
      let feed = reader(url)
      let key = feed.prefix + day + "/" + digest(url + " document-layout")
      let body = feed.capture(root + "/origins/pages", key, true, _ => {
        fail("offline")
      }) catch {
        _ => continue
      }
      if digest(unescape(award_text(body, spaces=true))) != hash {
        continue
      }
      hosts.insert(host)
      out.push({
        host,
        entry: "https://" + host + "/",
        label: title[:title.length().min(52)].to_owned(),
        via: url,
        digest: hash,
        page: 1,
      })
    }
  }
  publisher_citations(root, day, out, hosts)
  method_references(root, out, hosts)
  out.sort_by((a, b) => a.host.compare(b.host))
  out
}

///|
fn attr_value(tag : String, name : String) -> String {
  let dbl = between(tag, " " + name + "=\"", "\"")
  if dbl.is_empty() {
    between(tag, " " + name + "='", "'")
  } else {
    dbl
  }
}

///|
fn public_query(s : String) -> String {
  let hex = @crypto.bytes_to_hex_string(@utf8.encode(s))
  let b = StringBuilder()
  for i = 0; i < hex.length(); i = i + 2 {
    b.write_string("%" + hex[i:i + 2].to_owned())
  }
  b.to_string()
}

///|
/// Only advertised, anonymous reads. The generated program may select a
/// concrete request by index, never construct a URL, field or header.
fn advertised_reads(
  url : String,
  html : String,
  words : Array[String],
) -> Array[(String, String)] {
  let clean = without_comments(html)
  let host = host_of(url)
  let out = []
  let mut skip = false
  let mut form : String? = None
  let mut input = ""
  for part in clean.split("<") {
    guard part.find(">") is Some(n) else { continue }
    let tag = collapse(part[:n].to_owned())
    let low = tag.to_lower()
    if low.has_prefix("script") || low.has_prefix("style") {
      skip = true
    }
    if low == "/script" || low == "/style" {
      skip = false
    }
    if skip {
      continue
    }
    if low.has_prefix("link ") &&
      attr_value(low, "type") is ("application/json" | "application/feed+json") &&
      publisher_link(url, attr_value(tag, "href")) is Some(dest) &&
      host_of(dest) == host {
      out.push((dest, "JSON GET"))
    }
    if low.has_prefix("form ") {
      form = None
      input = ""
      let action = attr_value(tag, "action")
      let base = if action.is_empty() || action == url {
        Some(url)
      } else {
        publisher_link(url, action)
      }
      if attr_value(low, "method") is ("" | "get") &&
        !low.contains("post") &&
        base is Some(dest) &&
        host_of(dest) == host &&
        !dest.contains("?") &&
        (
          low.contains("search") ||
          low.contains("搜索") ||
          low.contains("检索")
        ) {
        form = Some(dest)
      }
    } else if low.has_prefix("input ") && form is Some(_) {
      let name = attr_value(tag, "name")
      let kind = attr_value(low, "type")
      if kind is ("search" | "text" | "") && key(name) && input.is_empty() {
        input = name
      } else if kind != "submit" {
        form = None
      }
    } else if low == "/form" {
      if form is Some(dest) && !input.is_empty() {
        for term in words[:words.length().min(3)] {
          let endpoint = dest + "?" + input + "=" + public_query(term)
          if host_of(endpoint) == host {
            out.push((endpoint, "搜索 GET " + input + " " + term))
          }
        }
      }
      form = None
    }
    if out.length() >= 12 {
      break
    }
  }
  out + reader_links(url, clean, files=true).filter(p => host_of(p.0) == host)
}

///|
/// Keep JSON records separate. Nested arrays can be under any publisher's
/// field names. Follow only literal paths returned by the same site.
fn json_publication(
  url : String,
  value : Json,
) -> (Array[String], Array[(String, String)]) {
  let rows = []
  let links = []
  fn walk(v : Json, depth : Int32) -> Unit {
    if depth > 10 || rows.length() >= 1000 {
      return
    }
    match v {
      Array(items) =>
        for item in items {
          walk(item, depth + 1)
        }
      Object(fields) => {
        let parts = []
        let paths = []
        for k, item in fields {
          match item {
            String(s) if s.has_prefix("/") || s.has_prefix("https://") =>
              if publisher_link(url, s, files=true) is Some(u) &&
                host_of(url) == host_of(u) {
                paths.push(u)
              }
            String(s) if !s.is_blank() => parts.push(k + " " + collapse(s))
            Number(_, ..) => parts.push(k + " " + item.stringify())
            _ => walk(item, depth + 1)
          }
        }
        let line = parts.join(" | ")
        if !line.is_empty() {
          rows.push(line)
          for u in paths {
            if links.length() < 300 {
              links.push((u, line[:line.length().min(85)].to_owned()))
            }
          }
        }
      }
      String(s) => rows.push(s)
      _ => ()
    }
  }
  walk(value, 0)
  (reader_rows(rows.join("\n")), links)
}
