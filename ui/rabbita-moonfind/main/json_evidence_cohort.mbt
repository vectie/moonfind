///|
#derive(Debug, Eq)
struct JsonEvidenceCohortDraft {
  first_pointer : String
  first_value : String
  second_pointer : String
  second_value : String
  any : Bool
}

///|
#derive(Debug, Eq, FromJson, ToJson)
struct JsonEvidenceCohortCondition {
  pointer : String
  value : String
}

///|
#derive(Debug, Eq, FromJson, ToJson)
struct JsonEvidenceCohortRow {
  record_number : Int32
  source_line : Int32
  record_pointer : String
  status : String
  results : Array[String]
  values : Array[JsonEvidenceLensRow]
}

///|
#derive(Debug, Eq, FromJson, ToJson)
struct JsonEvidenceCohort {
  total : Int32
  mode : String
  conditions : Array[JsonEvidenceCohortCondition]
  matched : Array[Int32]
  excluded : Array[Int32]
  unresolved : Array[Int32]
  rows : Array[JsonEvidenceCohortRow]
}

///|
fn empty_json_evidence_cohort_draft() -> JsonEvidenceCohortDraft {
  {
    first_pointer: "",
    first_value: "",
    second_pointer: "",
    second_value: "",
    any: false,
  }
}

///|
// Both projections come from the existing lossless source parser. Numeric
// equality deliberately compares source tokens; JSON.parse only decodes strings
// and validates the requested scalar, never supplies a numeric comparison value.
fn json_evidence_cohort_text(
  responses_json : String,
  values_json : String,
  any : Bool,
) -> String {
  evidence_result(() => evidence_cohort(responses_json, values_json, any))
}

///|
fn json_evidence_cohort(state : JsonEvidenceView) -> JsonEvidenceCohort raise {
  guard state.source is Some(source) && state.table is Some(table) else {
    fail("Explore a current JSON or JSONL capture before previewing a cohort.")
  }
  let draft = state.cohort_draft
  guard !draft.first_pointer.is_empty() else {
    fail("Enter the first condition's field pointer.")
  }
  guard !draft.second_pointer.is_empty() || draft.second_value.is_empty() else {
    fail(
      "Enter a second field pointer, or clear its value to use one condition.",
    )
  }
  let pointers = [draft.first_pointer]
  let values = [draft.first_value]
  if !draft.second_pointer.is_empty() {
    pointers.push(draft.second_pointer)
    values.push(draft.second_value)
  }
  let responses = pointers.map(pointer => {
    json_evidence_parse_mode(
      source.content_hex,
      state.pointer,
      table.format == "jsonl",
      pointer,
    )
  })
  match
    @json.parse(
      json_evidence_cohort_text(
        Json(responses).stringify(),
        Json(values).stringify(),
        draft.any,
      ),
    ) {
    { "error": String(message), .. } => fail(message)
    { "cohort": cohort, .. } => @json.from_json(cohort)
    _ => fail("JSON cohort inspection is unavailable.")
  }
}

///|
fn json_evidence_cohort_selection(
  cohort : JsonEvidenceCohort,
  status : String,
) -> Array[Int32] raise {
  match status {
    "match" => cohort.matched.copy()
    "unresolved" => cohort.unresolved.copy()
    _ => fail("Choose matching or unresolved records from the current preview.")
  }
}
