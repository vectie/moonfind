///|
// A deliberately bounded, inert RSS 2.0 XML subset. No DOM, URL, network,
// external entity, stylesheet, image or enclosure API is used.
fn rss_source_capture(
  name : String,
  hex : String,
  captured_at : String,
) -> String {
  evidence_result(() => rss_capture(name, hex, captured_at))
}

///|
fn rss_source_choose(
  capture : (String, String, String) -> String,
  done : (String) -> Unit,
) -> Unit {
  local_picker(
    ".rss,.xml",
    Capture(capture, "Choose one RSS 2.0 feed up to 32 KiB."),
    done,
  )
}

///|
fn rss_source_loaded(view : BriefView, raw : String) -> BriefView raise {
  let payload = @json.parse(raw)
  if payload is { "error": String(message), .. } {
    fail(message)
  }
  guard payload is { "sources": sources, .. } else {
    fail("No RSS capture returned.")
  }
  let sources : Array[BriefInputSource] = @json.from_json(sources)
  if sources.is_empty() {
    return view
  }
  guard sources.length() == 2 &&
    sources.all(source => source.content_hex.length() <= 65536) else {
    fail(
      "RSS import needs its unchanged original and structured items, each up to 32 KiB.",
    )
  }
  let combined = view.draft.sources + sources
  guard combined.length() <= 8 &&
    combined.fold(init=0, (sum, source) => sum + source.content_hex.length()) <=
    262144 else {
    fail(
      "RSS import needs two free source slots and must fit the 128 KiB dossier limit.",
    )
  }
  let source = sources[1]
  let table = json_evidence_table(source, "/items")
  {
    ..brief_edited(view, { ..view.draft, sources: combined, }),
    json_evidence: {
      ..empty_json_evidence_view(),
      slot: combined.length(),
      source: Some(source),
      pointer: "/items",
      table: Some(table),
      csv_fields: "[\"/title\",\"/link\",\"/pubDate\",\"/author\"]",
    },
  }
}
