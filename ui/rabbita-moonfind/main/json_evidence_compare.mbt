///|
#derive(Debug, Eq, FromJson)
struct JsonEvidenceComparison {
  text : String
  added : Int32
  removed : Int32
  changed : Int32
  unchanged_fields : Int32
}

///|
// Join two independently parsed captures by an explicit unique typed key.
// Selected field kinds and original tokens are compared without numeric coercion.
fn json_evidence_compare_text(
  before_json : String,
  after_json : String,
  metadata_json : String,
) -> String {
  evidence_result(() => {
    compare_snapshots(
      evidence_snapshot(before_json, "Before"),
      evidence_snapshot(after_json, "After"),
      metadata_json,
    )
  })
}

///|
fn json_evidence_comparison(view : BriefView) -> JsonEvidenceComparison raise {
  let state = view.json_evidence
  guard state.source is Some(before) &&
    state.table is Some(table) &&
    view.draft.sources.get(state.slot - 1) == Some(before) else {
    fail("Explore a current before source first.")
  }
  guard state.compare_source is Some(after) &&
    view.draft.sources.get(state.compare_slot - 1) == Some(after) &&
    state.compare_slot != state.slot else {
    fail(
      "Choose a different current after source. Reselect it if the source list changed.",
    )
  }
  let fields : Array[String] = match
    @json.parse(json_evidence_csv_fields_text(state.compare_fields)) {
    { "fields": fields, .. } => @json.from_json(fields)
    { "error": String(message), .. } => fail(message)
    _ => fail("Choose comparison field pointers.")
  }
  let pointers = [state.compare_key] + fields
  let before_fields = pointers.map(pointer => {
    json_evidence_parse_mode(
      before.content_hex,
      state.pointer,
      table.format == "jsonl",
      pointer,
    )
  })
  let after_fields = pointers.map(pointer => {
    json_evidence_parse_mode(
      after.content_hex,
      state.compare_pointer,
      state.compare_lines,
      pointer,
    )
  })
  let metadata : Json = {
    "brief_id": view.draft.brief_id,
    "before": {
      "slot": state.slot,
      "name": before.name,
      "origin": before.origin,
      "captured_at": before.captured_at,
      "kind": before.kind,
      "array_pointer": state.pointer,
    },
    "after": {
      "slot": state.compare_slot,
      "name": after.name,
      "origin": after.origin,
      "captured_at": after.captured_at,
      "kind": after.kind,
      "array_pointer": state.compare_pointer,
    },
  }
  match
    @json.parse(
      json_evidence_compare_text(
        Json(before_fields).stringify(),
        Json(after_fields).stringify(),
        metadata.stringify(),
      ),
    ) {
    { "comparison": comparison, .. } => @json.from_json(comparison)
    { "error": String(message), .. } => fail(message)
    _ => fail("Snapshot comparison is unavailable.")
  }
}

///|
fn json_evidence_compare_download(content : String) -> String {
  web_download(
    web(content),
    "moonfind-json-snapshot-comparison.json",
    "application/json",
    "Comparison download failed; your sources and comparison settings remain available. Try again.",
  )
}
