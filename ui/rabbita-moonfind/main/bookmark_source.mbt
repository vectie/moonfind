///|
// A bounded parser for saved Netscape bookmark exports, never an HTML document
// renderer. It has no DOM, URL, network, script or entity-expansion capability.
fn bookmark_source_capture(
  name : String,
  hex : String,
  captured_at : String,
) -> String {
  evidence_result(() => bookmark_capture(name, hex, captured_at))
}

///|
fn bookmark_source_choose(
  capture : (String, String, String) -> String,
  done : (String) -> Unit,
) -> Unit {
  local_picker(
    ".html,.htm",
    Capture(capture, "Choose one bookmark export up to 32 KiB."),
    done,
  )
}

///|
fn bookmark_source_loaded(view : BriefView, raw : String) -> BriefView raise {
  let payload = @json.parse(raw)
  if payload is { "error": String(message), .. } {
    fail(message)
  }
  guard payload is { "sources": sources, .. } else {
    fail("No bookmark capture returned.")
  }
  let sources : Array[BriefInputSource] = @json.from_json(sources)
  if sources.is_empty() {
    return view
  }
  guard sources.length() == 2 &&
    sources.all(source => source.content_hex.length() <= 65536) else {
    fail(
      "Bookmark import needs its original and structured queue, each up to 32 KiB.",
    )
  }
  let combined = view.draft.sources + sources
  guard combined.length() <= 8 &&
    combined.fold(init=0, (sum, source) => sum + source.content_hex.length()) <=
    262144 else {
    fail(
      "Bookmark import needs two free source slots and must fit the 128 KiB dossier limit.",
    )
  }
  let source = sources[1]
  let table = json_evidence_table(source, "/bookmarks")
  {
    ..brief_edited(view, { ..view.draft, sources: combined, }),
    json_evidence: {
      ..empty_json_evidence_view(),
      slot: combined.length(),
      source: Some(source),
      pointer: "/bookmarks",
      table: Some(table),
      csv_fields: "[\"/title\",\"/url\",\"/folder_path\",\"/add_date\",\"/description\"]",
    },
  }
}
