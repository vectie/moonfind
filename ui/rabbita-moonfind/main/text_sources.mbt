///|
fn web_match(
  text : String,
  pattern : String,
  flags~ : String = "",
) -> Array[String] {
  let result = web_call(web_regex(pattern, flags~), "exec", [web(text)])
  if !web_defined(result) {
    return []
  }
  let len : Int32 = result.get_with_string("length")
  [
    for i in 0..<len => web_attr(result, i.to_string())
  ]
}

///|
fn source_lines(text : String) -> Array[String] {
  transcript_correction_text(text).split("\n").map(s => s.to_owned()).collect()
}

///|
priv struct SourceLine {
  start : Int32
  end : Int32
  body : String
  eol : String
}

///|
/// UTF-16 offsets let excerpts and replacement cues retain their exact
/// original delimiters and byte order mark.
fn source_spans(text : String) -> Array[SourceLine] {
  let spans : Array[SourceLine] = []
  let mut start = 0
  let mut at = 0
  while at < text.length() {
    let code = text.at(at).to_int()
    if code != 13 && code != 10 {
      at += 1
      continue
    }
    let end = if code == 13 &&
      at + 1 < text.length() &&
      text.at(at + 1).to_int() == 10 {
      at + 2
    } else {
      at + 1
    }
    spans.push({
      start,
      end,
      body: text[start:at].to_owned(),
      eol: text[at:end].to_owned(),
    })
    start = end
    at = end
  }
  spans.push({
    start,
    end: text.length(),
    body: text[start:].to_owned(),
    eol: "",
  })
  spans
}

///|
fn dossier_results(
  sources : String,
  query : String,
  fold : Bool,
) -> DossierResults raise {
  let hits : Array[DossierHit] = []
  let skipped_slots : Array[Int32] = []
  let blank : DossierResults = {
    hits,
    matching_lines: 0,
    omitted: 0,
    skipped_slots,
    issue: "",
  }
  if query.is_empty() {
    return blank
  }
  if query.length() > 256 || query.contains("\r") || query.contains("\n") {
    return {
      ..blank,
      issue: "Use a single-line literal of at most 256 UTF-16 units.",
    }
  }
  let list : Array[BriefInputSource] = @json.from_json(@json.parse(sources))
  if list.length() > 8 {
    return { ..blank, issue: "At most 8 loaded captures can be searched.", }
  }
  fn normalize(s : String) {
    if fold {
      String::from_iter(s.iter().map(c => c.to_ascii_lowercase()))
    } else {
      s
    }
  }
  let needle = normalize(query)
  let mut matching_lines = 0
  for index, source in list {
    let hex = source.content_hex
    if hex.length() > 65536 {
      skipped_slots.push(index + 1)
      continue
    }
    let decoded = @utf8.decode(@hex.decode(hex)) catch {
      _ => {
        skipped_slots.push(index + 1)
        continue
      }
    }
    for line_number, line in source_lines(decoded) {
      guard normalize(line).find(needle) is Some(at) else { continue }
      matching_lines += 1
      if hits.length() >= 200 {
        continue
      }
      let chars = line.iter().collect()
      let start = (line[:at].iter().count() - 60).max(0)
      let end = (start + 240).min(chars.length())
      let context = (if start > 0 { "…" } else { "" }) +
        String::from_array(chars[start:end]) +
        (if end < chars.length() { "…" } else { "" })
      hits.push({
        slot: index + 1,
        name: source.name,
        line: line_number + 1,
        context,
      })
    }
  }
  {
    hits,
    matching_lines,
    omitted: matching_lines - hits.length(),
    skipped_slots,
    issue: "",
  }
}

///|
fn cue_time(raw : String, vtt : Bool) -> Int32 raise {
  let pattern = if vtt {
    "^(?:([0-9]{2}):)?([0-5][0-9]):([0-5][0-9])\\.([0-9]{3})$"
  } else {
    "^([0-9]{2}):([0-5][0-9]):([0-5][0-9]),([0-9]{3})$"
  }
  let groups = web_match(raw, pattern)
  guard groups.length() == 5 else {
    fail(
      if vtt {
        "Use mm:ss.mmm or hh:mm:ss.mmm timestamps (up to 99 hours)."
      } else {
        "Use SubRip hh:mm:ss,mmm timestamps (up to 99 hours)."
      },
    )
  }
  fn part(index : Int32) {
    if groups[index].is_empty() {
      0
    } else {
      try! @string.parse_int(groups[index], radix=10)
    }
  }
  ((part(1) * 60 + part(2)) * 60 + part(3)) * 1000 + part(4)
}

///|
fn timed_capture(hex : String) -> TranscriptCapture raise {
  guard hex.length() <= 65536 && web_test(hex, "^(?:[0-9a-f]{2})*$") else {
    fail("Choose canonical UTF-8 transcript bytes up to 32 KiB.")
  }
  let raw = checked_text(@hex.decode(hex))
  let lines = source_lines(
    if raw.has_prefix("\u{feff}") {
      raw[1:].to_owned()
    } else {
      raw
    },
  )
  let vtt = web_test(lines[0], "^WEBVTT(?:[ \\t].*)?$") &&
    !lines[0].contains("-->")
  guard vtt || web_test(lines[0], "^[0-9]+$") else {
    fail("Expected a WEBVTT header or a numeric SubRip (SRT) cue identifier.")
  }
  let mut at = if vtt { 1 } else { 0 }
  while vtt && at < lines.length() && !lines[at].is_empty() {
    guard !lines[at].contains("-->") && !lines[at].has_prefix("X-TIMESTAMP-MAP") else {
      fail(
        "Use a blank line after the header and local cue timestamps without X-TIMESTAMP-MAP.",
      )
    }
    at += 1
  }
  let cues : Array[TranscriptCue] = []
  let mut ignored_blocks = 0
  while at < lines.length() {
    if lines[at].is_empty() {
      at += 1
      continue
    }
    let begin = at
    while at < lines.length() && !lines[at].is_empty() {
      at += 1
    }
    let initial = lines[begin]
    if vtt && web_test(initial, "^(?:NOTE(?:[ \\t]|$)|STYLE$|REGION$)") {
      ignored_blocks += 1
      continue
    }
    guard vtt || web_test(initial, "^[0-9]+$") else {
      fail(
        "Expected a numeric SubRip cue identifier at source line " +
        (begin + 1).to_string() +
        ".",
      )
    }
    let identifier = if vtt && initial.contains("-->") { "" } else { initial }
    let position = if identifier.is_empty() { begin } else { begin + 1 }
    let label = (position + 1).to_string() + "."
    let timing = lines.get(position).unwrap_or("")
    let pattern = if vtt {
      "^(\\S+)[ \\t]+-->[ \\t]+(\\S+)(?:[ \\t]+[^\\r\\n]*)?$"
    } else {
      "^(\\S+)[ \\t]+-->[ \\t]+(\\S+)[ \\t]*$"
    }
    guard web_match(timing, pattern) is [_, start, finish] else {
      fail("Expected cue timing at source line " + label)
    }
    let start_ms = cue_time(start, vtt)
    let end_ms = cue_time(finish, vtt)
    guard end_ms > start_ms else {
      fail("Cue end must follow its start at line " + label)
    }
    if cues.last() is Some(previous) && start_ms < previous.start_ms {
      fail(
        "Cue start times must be in source order. Overlapping cues are supported.",
      )
    }
    let text = lines[position + 1:at].to_owned().join("\n")
    guard !web_trim(text).is_empty() else {
      fail("Cue text is empty at source line " + label)
    }
    guard !text.contains("-->") else {
      fail("Unexpected cue timing in payload; separate cues with a blank line.")
    }
    let speaker = if vtt {
      web_match(text, "^<v(?:\\.[^ >]+)*[ \\t]+([^>]+)>").get(1).unwrap_or("")
    } else {
      ""
    }
    cues.push({
      number: cues.length() + 1,
      identifier,
      line: position + 1,
      start_ms,
      end_ms,
      timing,
      speaker,
      text,
    })
    guard cues.length() <= 512 else { fail("Use at most 512 transcript cues.") }
  }
  guard !cues.is_empty() else { fail("No timed transcript cues were found.") }
  { format: if vtt { "webvtt" } else { "subrip" }, cues, ignored_blocks, }
}

///|
fn transcript_corrected_bytes(
  hex : String,
  capture_json : String,
  corrections_json : String,
) -> String raise {
  let raw = @utf8.decode(@hex.decode(hex))
  let source : TranscriptCapture = @json.from_json(@json.parse(capture_json))
  let edits : Array[TranscriptCorrection] = @json.from_json(
    @json.parse(corrections_json),
  )
  let lines = source_spans(raw)
  let changes : Array[(Int32, Int32, String)] = []
  let seen : Array[Int32] = []
  for edit in edits {
    guard edit.number > 0 &&
      source.cues.get(edit.number - 1) is Some(cue) &&
      !seen.contains(edit.number) else {
      fail("Choose distinct current transcript cues.")
    }
    seen.push(edit.number)
    let text = edit.text
    let blocks = source_lines(text)
    guard !text.is_empty() &&
      !text.contains("\r") &&
      blocks.iter().all(line => !web_trim(line).is_empty()) &&
      !text.contains("-->") &&
      !web_test(text, "[\\u0000-\\u0008\\u000b\\u000c\\u000e-\\u001f\\u007f]") else {
      fail(
        "Cue text must be nonempty, with no blank lines, timing arrows or binary control characters.",
      )
    }
    guard lines.get(cue.line - 1) is Some(timing) && timing.body == cue.timing else {
      fail("Transcript cue locator changed. Reopen the source.")
    }
    let mut end = cue.line
    while end < lines.length() && !lines[end].body.is_empty() {
      end += 1
    }
    guard end > cue.line &&
      lines[cue.line:end].iter().map(l => l.body).collect().join("\n") ==
      cue.text else {
      fail("Transcript cue text changed. Reopen the source.")
    }
    let first = lines[cue.line]
    let last = lines[end - 1]
    let delimiter = if !first.eol.is_empty() {
      first.eol
    } else if !timing.eol.is_empty() {
      timing.eol
    } else {
      "\n"
    }
    changes.push((first.start, last.end, blocks.join(delimiter) + last.eol))
  }
  changes.sort_by((a, b) => b.0.compare(a.0))
  let mut result = raw
  for (start, end, replacement) in changes {
    result = result[:start].to_owned() + replacement + result[end:].to_owned()
  }
  let bytes = @utf8.encode(result)
  guard bytes.length() <= 32768 else {
    fail(
      "Revised transcript exceeds 32 KiB. Shorten the correction or use a smaller source.",
    )
  }
  @hex.encode(bytes)
}
