///|
fn json_lines_table(source : BriefInputSource) -> JsonEvidenceTable raise {
  match
    @json.parse(json_evidence_parse_mode(source.content_hex, "", true, "")) {
    { "error": String(message), .. } => fail(message)
    { "table": table, .. } => @json.from_json(table)
    _ => fail("JSONL evidence could not be read.")
  }
}

///|
fn json_lines_choose(done : (String) -> Unit) -> Unit {
  local_picker(".jsonl,.ndjson,.txt", JsonLines, done)
}
