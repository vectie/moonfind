///|
#derive(Debug, Eq, FromJson, ToJson)
struct JsonEvidencePairValue {
  kind : String
  display : String
}

///|
#derive(Debug, Eq, FromJson, ToJson)
struct JsonEvidencePairRow {
  record_number : Int32
  source_line : Int32
  record_pointer : String
  values : Array[JsonEvidenceLensRow]
}

///|
#derive(Debug, Eq, FromJson, ToJson)
struct JsonEvidencePairGroup {
  pair_number : Int32
  first : JsonEvidencePairValue
  second : JsonEvidencePairValue
  scalar : Bool
  count : Int32
  records : Array[Int32]
  rows : Array[JsonEvidencePairRow]
}

///|
#derive(Debug, Eq, FromJson, ToJson)
struct JsonEvidencePairs {
  first_pointer : String
  second_pointer : String
  total : Int32
  scalar_count : Int32
  gap_count : Int32
  groups : Array[JsonEvidencePairGroup]
}

///|
// Count observed pairs from two projections of the SAME lossless intake.
// No source value passes through Number; strings group by decoded exact text.
// Missing/blocked/container kinds form explicitly non-scalar groups, never
// invented scalar values. Each source row belongs to exactly one pair.
fn json_evidence_pairs_text(responses_json : String) -> String {
  evidence_result(() => evidence_pairs(responses_json))
}

///|
fn json_evidence_pairs(state : JsonEvidenceView) -> JsonEvidencePairs raise {
  guard state.source is Some(source) && state.table is Some(table) else {
    fail("Explore a current JSON or JSONL capture before comparing two fields.")
  }
  let responses = [state.pair_first_pointer, state.pair_second_pointer].map(pointer => {
    json_evidence_parse_mode(
      source.content_hex,
      state.pointer,
      table.format == "jsonl",
      pointer,
    )
  })
  match @json.parse(json_evidence_pairs_text(Json(responses).stringify())) {
    { "error": String(message), .. } => fail(message)
    { "pairs": pairs, .. } => @json.from_json(pairs)
    _ => fail("Two-field JSON breakdown is unavailable.")
  }
}

///|
fn json_evidence_pair_selection(
  pairs : JsonEvidencePairs,
  number : Int32,
) -> Array[Int32] raise {
  for group in pairs.groups {
    if group.pair_number == number {
      return group.records.copy()
    }
  }
  fail("Choose an observed pair from the current breakdown.")
}
