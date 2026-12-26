///|
/// Programs operate on source rows and links only. Each follow consumes one
/// existing anchor, each emit copies an unmodified window of visible text.
#derive(FromJson, ToJson)
priv struct CollectorCase {
  html : String
  expect : String
}

///|
#derive(FromJson, ToJson)
priv struct Collector {
  code : Array[String]
  tests : Array[CollectorCase]
}

///|
priv struct Rule {
  op : String
  a : Int32
  b : Int32
  clauses : Array[Array[String]]
}

///|
fn compile_reader(lines : Array[String]) -> Array[Rule] raise {
  guard lines.length() is (2..<=18) else {
    fail("Expected 2 to 18 instructions")
  }
  let rules = []
  for line in lines {
    guard line.length() <= 220 &&
      !line.contains("\n") &&
      line.trim().split_once(" ") is Some((op, tail)) else {
      fail("Invalid instruction")
    }
    let mut rest = tail
    let args = [0, 0]
    let count = match op {
      "follow" => 1
      "emit" => 2
      "skip" => 0
      _ => fail("Unknown instruction " + op.to_owned())
    }
    for i in 0..<count {
      guard rest.trim().split_once(" ") is Some((n, more)) else {
        fail("Missing argument " + op.to_owned())
      }
      args[i] = @string.parse_int(n)
      guard args[i] >= (if op == "follow" { 1 } else { 0 }) &&
        args[i] <= (if op == "follow" { 5 } else { 3 }) else {
        fail("Depth 1..5, context 0..3")
      }
      rest = more
    }
    let clauses = []
    for group in rest.split("|") {
      let words = []
      for raw in group.split("&") {
        let word = raw.trim().to_owned().to_lower()
        guard word.length() is (2..<=64) && !word.contains("://") else {
          fail("Use literal fragments of 2..64 characters")
        }
        words.push(word)
      }
      clauses.push(words)
    }
    rules.push(Rule::{ op: op.to_owned(), a: args[0], b: args[1], clauses, })
  }
  guard rules.any(r => r.op == "emit") &&
    rules.any(r => r.op == "follow" && r.a == 1) else {
    fail("Need both follow 1 and emit")
  }
  rules
}

///|
fn Rule::rank(self : Rule, text : String) -> Int32? {
  self.clauses.search_by(words => words.iter().all(w => text.contains(w)))
}

///|
/// Split at block boundaries but preserve inline markup, neighboring units
/// and table columns. The visible text digest matches cross-site discovery.
fn reader_rows(body : String) -> Array[String] {
  let rows = []
  let seen = Set([])
  for raw in body.split("\n") {
    let text = collapse(raw.to_owned())
    if text.length() >= 32 {
      if seen.contains(text) {
        continue
      }
      seen.insert(text)
    }
    let mut pos = 0
    while pos < text.length() && rows.length() < 4000 {
      let mut stop = (pos + 350).min(text.length())
      if stop < text.length() && text[stop] >= 0xdc00 && text[stop] <= 0xdfff {
        stop -= 1
      }
      rows.push(text[pos:stop].to_owned())
      pos = stop
    }
    if rows.length() >= 4000 {
      break
    }
  }
  rows
}

///|
fn extract_rows(
  rules : Array[Rule],
  rows : Array[String],
  terms : Array[String],
) -> Array[String] {
  let low = rows.map(s => s.to_lower())
  let excluded = low.map(s => {
    rules.any(r => r.op == "skip" && r.rank(s) is Some(_))
  })
  let choices = []
  let seen = Set([])
  for k, r in rules {
    if r.op != "emit" {
      continue
    }
    for i, s in low {
      guard !excluded[i] && r.rank(s) is Some(rank) else { continue }
      let mut a = i
      let mut b = i
      while a > 0 &&
            a > i - r.a &&
            !excluded[a - 1] &&
            rows[a - 1:i + 1].to_owned().join(" ").length() <= 540 {
        a -= 1
      }
      while b + 1 < rows.length() &&
            b < i + r.b &&
            !excluded[b + 1] &&
            rows[a:b + 2].to_owned().join(" ").length() <= 640 {
        b += 1
      }
      let piece = redact_numbers(rows[a:b + 1].to_owned().join(" "))
      if !seen.contains(piece) {
        seen.insert(piece)
        let hits = terms.filter(t => s.contains(t.to_lower())).length()
        choices.push((hits * 1000 - k * 20 - rank, piece))
      }
      if choices.length() >= 100 {
        break
      }
    }
    if choices.length() >= 100 {
      break
    }
  }
  choices.sort_by((a, b) => b.0.compare(a.0))
  let out : Array[String] = []
  for (_, s) in choices {
    if !out.any(other => other.contains(s)) {
      out.push(s)
    }
    if out.length() == 4 {
      break
    }
  }
  out
}

///|
fn reader_tests(
  rules : Array[Rule],
  tests : Array[CollectorCase],
) -> Unit raise {
  guard tests.length() is (2..<=64) &&
    tests.any(c => c.expect.is_empty()) &&
    tests.any(c => c.expect.length() >= 2) else {
    fail("Supply both positive and negative HTML examples")
  }
  for i, c in tests {
    guard c.html.length() is (4..<=800) && c.html.contains("<") else {
      fail("Invalid HTML example")
    }
    let body = unescape(award_text(without_comments(c.html), spaces=true))
    let got = extract_rows(rules, reader_rows(body), [])
    guard (if c.expect.is_empty() {
      got.is_empty()
    } else {
      got.any(t => t.contains(c.expect))
    }) else {
      fail("Test \{i} expected [\{c.expect}], got " + got.join(" / "))
    }
    // Test that the same example hidden in script cannot be extracted.
    if !c.expect.is_empty() {
      let hidden = "<script>" +
        c.expect +
        "</script><style>" +
        c.expect +
        "</style>"
      guard extract_rows(rules, reader_rows(award_text(hidden, spaces=true)), []).is_empty() else {
        fail("Leaked script content")
      }
    }
  }
}

///|
/// The only allowed site change is a publisher's explicit local-language
/// mirror with the same brand. No program can construct or supply a URL.
fn publisher_link(
  parent : String,
  href : String,
  files~ : Bool = false,
) -> String? {
  let host = host_of(parent)
  let raw = clean_link(href)
  guard !raw.is_empty() && !raw.has_prefix("//") else { return None }
  let mut u = if raw.has_prefix("/") {
    "https://" + host + raw
  } else if raw.contains(":") {
    raw
  } else if parent.rev_find("/") is Some(i) {
    parent[:i + 1].to_owned() + raw
  } else {
    return None
  }
  if u.has_prefix("https://") && !u[8:].contains("/") {
    u = u + "/"
  }
  let peer = host_of(u)
  guard !peer.is_empty() &&
    u != parent &&
    (files || !u.to_lower().has_suffix(".pdf")) else {
    return None
  }
  if peer != host {
    let labels = host
      .strip_prefix("www.")
      .unwrap_or(host[:])
      .split(".")
      .to_array()
    guard labels is [brand, "com" | "net" | "org"] &&
      [
        "www." + brand.to_owned() + ".cn",
        brand.to_owned() + ".cn",
        "www." + brand.to_owned() + ".com.cn",
        brand.to_owned() + ".com.cn",
      ].contains(peer) else {
      return None
    }
  }
  if u.split_once("?") is Some((_, query)) &&
    !query
    .split("&")
    .all(p => {
      p.split_once("=") is Some((key, val)) &&
      key.length() is (1..<=16) &&
      val.length() is (1..<=10) &&
      digits(val.to_owned())
    }) {
    return None
  }
  Some(u)
}

///|
fn without_comments(html : String) -> String {
  if !html.contains("<!--") {
    return html
  }
  let out = StringBuilder()
  let mut remaining = html[:]
  while remaining.split_once("<!--") is Some((before, after)) {
    out.write_string(before.to_owned())
    guard after.split_once("-->") is Some((_, rest)) else {
      return out.to_string()
    }
    remaining = rest
  }
  out.write_string(remaining.to_owned())
  out.to_string()
}

///|
fn reader_links(
  url : String,
  html : String,
  files~ : Bool = false,
) -> Array[(String, String)] {
  let links : Array[(String, String)] = []
  let seen = Map([])
  let mut skip = false
  let mut current = None
  for chunk in without_comments(html).split("<") {
    guard chunk.find(">") is Some(n) else { continue }
    let tag = chunk[:n].to_owned()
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
    if low == "/a" {
      current = None
      continue
    }
    if !low.has_prefix("a ") {
      if current is Some(index) {
        let (dest, previous) = links[index]
        let more = collapse(unescape(chunk[n + 1:].to_owned()))
        if !more.is_empty() && previous.length() < 85 {
          let merged = (previous + " " + more).trim().to_owned()
          links[index] = (
            dest,
            redact_numbers(merged[:merged.length().min(110)].to_owned()),
          )
        }
      }
      continue
    }
    current = None
    let double = between(tag, " href=\"", "\"")
    let href = if double.is_empty() {
      between(tag, " href='", "'")
    } else {
      double
    }
    guard publisher_link(url, href, files~) is Some(dest) else { continue }
    if seen.get(dest) is Some(index) {
      current = Some(index)
      continue
    }
    let label = collapse(unescape(chunk[n + 1:].to_owned()))
    links.push(
      (dest, redact_numbers(label[:label.length().min(85)].to_owned())),
    )
    current = Some(links.length() - 1)
    seen[dest] = links.length() - 1
    if links.length() >= 300 {
      break
    }
  }
  links
}
