///|
#derive(Debug, Eq, FromJson)
struct JsonEvidenceCsv {
  text : String
  record_count : Int32
  field_count : Int32
  escaped_cells : Int32
}

///|
// JSON syntax permits literal whitespace and newlines in member names without
// conflating them with list delimiters. The shared lens validates each pointer.
fn json_evidence_csv_fields_text(input : String) -> String {
  evidence_result(() => {
    guard input.length() <= 49152 else {
      fail("Choose one to eight field pointers.")
    }
    let fields : Array[String] = @json.from_json(@json.parse(input))
    guard !fields.is_empty() &&
      fields.length() <= 8 &&
      fields
      .iter()
      .all(s => {
        s.has_prefix("/") && s.length() <= 1024 && !web_test(s, "~(?![01])")
      }) else {
      fail(
        "Use a JSON array of one to eight nonempty JSON Pointers, each up to 1,024 UTF-16 units.",
      )
    }
    guard evidence_unique(fields) else {
      fail("Choose each field pointer once.")
    }
    { "fields": Json(fields) }
  })
}

///|
// Consume the existing lossless per-field projections. Source numbers remain
// strings throughout; this is CSV serialization, never numeric calculation.
fn json_evidence_csv_text(
  responses_json : String,
  selected_json : String,
) -> String {
  evidence_result(() => project_csv(responses_json, selected_json))
}

///|
fn json_evidence_csv(view : BriefView) -> JsonEvidenceCsv raise {
  // The existing exporter checks source-slot identity. CSV carries locators,
  // but never copies a digest or pretends to be a complete source snapshot.
  ignore(json_evidence_export(view))
  let state = view.json_evidence
  let fields : Array[String] = match
    @json.parse(json_evidence_csv_fields_text(state.csv_fields)) {
    { "fields": fields, .. } => @json.from_json(fields)
    { "error": String(message), .. } => fail(message)
    _ => fail("Choose CSV field pointers.")
  }
  let source = state.source.unwrap()
  let table = state.table.unwrap()
  let responses = fields.map(pointer => {
    json_evidence_parse_mode(
      source.content_hex,
      state.pointer,
      table.format == "jsonl",
      pointer,
    )
  })
  match
    @json.parse(
      json_evidence_csv_text(
        Json(responses).stringify(),
        Json(state.selected).stringify(),
      ),
    ) {
    { "csv": csv, .. } => @json.from_json(csv)
    { "error": String(message), .. } => fail(message)
    _ => fail("Projected CSV evidence could not be exported.")
  }
}

///|
fn json_evidence_csv_download(content : String) -> String {
  web_download(
    web(content),
    "moonfind-selected-fields.csv",
    "text/csv",
    "CSV download failed; your source, field pointers and selections remain available. Try again.",
  )
}
