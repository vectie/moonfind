///|
// Strip JSON structural whitespace without parsing/re-serializing its values.
// The table comes from the lossless explorer; its raw records keep number and
// escape spellings. The array transport contains those records as strings.
fn json_evidence_ndjson_text(
  table_json : String,
  selected_json : String,
) -> String {
  evidence_result(() => project_ndjson(table_json, selected_json))
}

///|
fn json_evidence_ndjson(view : BriefView) -> String raise {
  // Reuse the existing current-source guard. No saved digest or provenance is
  // copied into this raw-record output; the original dossier remains canonical.
  ignore(json_evidence_export(view))
  let state = view.json_evidence
  let table = state.table.unwrap()
  match
    @json.parse(
      json_evidence_ndjson_text(
        Json(table).stringify(),
        Json(state.selected).stringify(),
      ),
    ) {
    { "text": String(text), .. } => text
    { "error": String(message), .. } => fail(message)
    _ => fail("NDJSON evidence could not be exported.")
  }
}

///|
fn json_evidence_ndjson_download(content : String) -> String {
  web_download(
    web(content),
    "moonfind-selected-records.ndjson",
    "application/x-ndjson",
    "NDJSON download failed; your source and selections remain available. Try again.",
  )
}
