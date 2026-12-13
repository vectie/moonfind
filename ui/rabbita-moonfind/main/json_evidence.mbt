///|
#derive(Debug, Eq, ToJson, FromJson)
struct JsonEvidenceCell {
  kind : String
  text : String
}

///|
#derive(Debug, Eq, ToJson, FromJson)
struct JsonEvidenceRow {
  record_number : Int32
  source_line : Int32
  pointer : String
  raw : String
  cells : Array[JsonEvidenceCell]
}

///|
#derive(Debug, Eq, ToJson, FromJson)
struct JsonEvidenceTable {
  format : String
  columns : Array[String]
  rows : Array[JsonEvidenceRow]
}

///|
#derive(Debug, Eq)
struct JsonEvidenceView {
  slot : Int32
  source : BriefInputSource?
  pointer : String
  table : JsonEvidenceTable?
  query : String
  selected : Array[Int32]
  lens_pointer : String
  lens : JsonEvidenceLens?
  cohort_draft : JsonEvidenceCohortDraft
  cohort : JsonEvidenceCohort?
  pair_first_pointer : String
  pair_second_pointer : String
  pairs : JsonEvidencePairs?
  csv_fields : String
  compare_slot : Int32
  compare_source : BriefInputSource?
  compare_pointer : String
  compare_lines : Bool
  compare_key : String
  compare_fields : String
}

///|
enum JsonEvidenceMsg {
  Source(Int32)
  Pointer(String)
  Explore
  ExploreLines
  ChooseLines
  LinesLoaded(Int32, String)
  Search(String)
  Toggle(Int32)
  SelectMatching
  SelectCoverage(Int32, String)
  LensPointer(String)
  ExploreLens
  SelectLens(String)
  CohortField(Int32, String)
  CohortAny(Bool)
  PreviewCohort
  SelectCohort(String)
  PairPointer(Int32, String)
  PreviewPairs
  SelectPair(Int32)
  Clear
  Download
  DownloadNdjson
  CsvFields(String)
  DownloadCsv
  CompareSource(Int32)
  CompareLines(Bool)
  CompareField(Int32, String)
  DownloadComparison
  Add
}

///|
fn empty_json_evidence_view() -> JsonEvidenceView {
  {
    slot: 0,
    source: None,
    pointer: "",
    table: None,
    query: "",
    selected: [],
    lens_pointer: "",
    lens: None,
    cohort_draft: empty_json_evidence_cohort_draft(),
    cohort: None,
    pair_first_pointer: "",
    pair_second_pointer: "",
    pairs: None,
    csv_fields: "[]",
    compare_slot: 0,
    compare_source: None,
    compare_pointer: "",
    compare_lines: false,
    compare_key: "",
    compare_fields: "[]",
  }
}

///|
// Validate JSON, then retain exact token spans. Numbers never pass through a
// floating-point value in the table or extract. JSON.parse is used only for
// syntax validation and decoding individual string tokens.
fn json_evidence_parse_mode(
  hex : String,
  pointer : String,
  lines : Bool,
  field_pointer : String,
) -> String {
  evidence_result(() => parse_evidence(hex, pointer, lines, field_pointer))
}

///|
fn json_evidence_table(
  source : BriefInputSource,
  pointer : String,
) -> JsonEvidenceTable raise {
  match
    @json.parse(
      json_evidence_parse_mode(source.content_hex, pointer, false, ""),
    ) {
    { "error": String(message), .. } => fail(message)
    { "table": table, .. } => @json.from_json(table)
    _ => fail("JSON evidence could not be read.")
  }
}

///|
fn json_evidence_fold(value : String) -> String {
  web_call(web(value), "toLowerCase", [])
  .to_string()
  .replace_all(old="ς", new="σ")
}

///|
fn json_evidence_matches(view : JsonEvidenceView) -> Array[JsonEvidenceRow] {
  let query = json_evidence_fold(view.query.trim().to_owned())
  view.table
  .map(table => {
    table.rows.filter(row => {
      query.is_empty() ||
      row.cells.any(cell => json_evidence_fold(cell.text).contains(query))
    })
  })
  .unwrap_or([])
}

///|
fn json_evidence_selected(view : JsonEvidenceView) -> Array[JsonEvidenceRow] {
  view.table
  .map(table => {
    table.rows.filter(row => view.selected.contains(row.record_number))
  })
  .unwrap_or([])
}

///|
fn sync_json_evidence(view : BriefView) -> BriefView {
  let state = view.json_evidence
  if state.source is Some(source) &&
    view.draft.sources.get(state.slot - 1) != Some(source) {
    { ..view, json_evidence: empty_json_evidence_view(), }
  } else {
    view
  }
}

///|
fn json_evidence_export(view : BriefView) -> String raise {
  let state = view.json_evidence
  guard state.source is Some(source) &&
    state.table is Some(table) &&
    view.draft.sources.get(state.slot - 1) == Some(source) else {
    fail("Explore a current JSON capture before exporting records.")
  }
  let records = json_evidence_selected(state)
  let (revision, digest) : (Json, Json) = match view.opened {
    Some(status) if status.state == "prepared" &&
      status.snapshot is Some(snapshot) &&
      snapshot.brief == view.draft &&
      snapshot.revision_id == status.revision_id &&
      snapshot.sources.get(state.slot - 1) is Some(saved) &&
      saved.slot == state.slot &&
      saved.name == source.name &&
      saved.origin == source.origin &&
      saved.captured_at == source.captured_at &&
      saved.kind == source.kind &&
      saved.byte_count * 2 == source.content_hex.length() =>
      (Json::string(status.revision_id), Json::string(saved.digest))
    _ => (Json::null(), Json::null())
  }
  let metadata : Json = {
    "contract_id": if table.format == "jsonl" {
      "moonfind.jsonl-evidence-extract.v1"
    } else {
      "moonfind.json-evidence-extract.v1"
    },
    "source_format": table.format,
    "brief_id": view.draft.brief_id,
    "prepared_revision_id": revision,
    "source": {
      "slot": state.slot,
      "name": source.name,
      "origin": source.origin,
      "captured_at": source.captured_at,
      "kind": source.kind,
      "host_recorded_digest": digest,
    },
    "array_pointer": if table.format == "jsonl" {
      Json::null()
    } else {
      Json::string(state.pointer)
    },
    "source_record_count": table.rows.length(),
    "selected_record_count": records.length(),
    "boundary": "Selected original JSON object records with escaped member JSON Pointers for keyed objects, zero-based array indexes or one-based physical source lines for JSONL. Keyed member identity is retained in source_pointer, not inserted into record fields. Original numeric tokens and object bytes are preserved; no truth or full-text verification is implied. The complete source stays in the brief but is not included in this extract. Review all fields before sharing.",
  }
  let header = metadata.stringify(indent=2)
  let body = records
    .map(row => {
      "{\"source_pointer\":" +
      (if table.format == "jsonl" {
        "null"
      } else {
        Json::string(row.pointer).stringify()
      }) +
      (if table.format == "jsonl" {
        ",\"source_line\":" + row.source_line.to_string()
      } else {
        ""
      }) +
      ",\"source_record\":" +
      row.record_number.to_string() +
      ",\"record\":" +
      row.raw +
      "}"
    })
    .join(",\n")
  // Keep the exact record spans outside metadata serialization.
  header.strip_suffix("}").unwrap().trim_end().to_owned() +
  ",\n  \"records\": [\n" +
  body +
  "\n  ]\n}\n"
}

///|
fn json_evidence_download(content : String) -> String {
  web_download(
    web(content),
    "moonfind-json-evidence-extract.json",
    "application/json",
    "JSON evidence download failed; your selections remain available. Try again.",
  )
}

///|
fn update_json_evidence(
  emit : @rabbita.Emit[Msg],
  action : JsonEvidenceMsg,
  view : BriefView,
) -> (@rabbita.Cmd, BriefView) {
  if view.pending {
    return (@rabbita.none, view)
  }
  let view = sync_json_evidence(view)
  let state = view.json_evidence
  let next = try {
    match action {
      ChooseLines => {
        let generation = view.generation
        return (
          @cmd.custom_cmd(scheduler => {
            json_lines_choose(raw => {
              scheduler.add(
                emit(BriefAction(JsonEvidence(LinesLoaded(generation, raw)))),
              )
            })
          }),
          view,
        )
      }
      LinesLoaded(generation, _) if generation != view.generation => view
      LinesLoaded(_, raw) => {
        let payload = @json.parse(raw)
        if payload is { "cancelled": True, .. } {
          return (@rabbita.none, view)
        }
        if payload is { "error": String(error), .. } {
          fail(error)
        }
        guard payload is { "source": value, .. } else {
          fail("No JSONL source was selected.")
        }
        let source : BriefInputSource = @json.from_json(value)
        let table = json_lines_table(source)
        guard view.draft.sources.length() < 8 &&
          view.draft.sources.fold(init=source.content_hex.length(), (
            total,
            source,
          ) => total + source.content_hex.length()) <=
          262144 else {
          fail(
            "JSONL import needs one available source slot and 128 KiB total space.",
          )
        }
        {
          ..brief_edited(view, {
            ..view.draft,
            sources: view.draft.sources + [source],
          }),
          json_evidence: {
            ..empty_json_evidence_view(),
            slot: view.draft.sources.length() + 1,
            source: Some(source),
            table: Some(table),
          },
        }
      }
      ExploreLines => {
        guard state.source is Some(source) else {
          fail("Choose a loaded JSONL source first.")
        }
        let table = json_lines_table(source)
        {
          ..view,
          json_evidence: {
            ..state,
            pointer: "",
            table: Some(table),
            selected: [],
            query: "",
            lens: None,
            cohort: None,
            pairs: None,
          },
          error: None,
        }
      }
      Source(slot) => {
        let source = view.draft.sources.get(slot - 1)
        {
          ..view,
          json_evidence: {
            ..empty_json_evidence_view(),
            slot: if source is Some(_) {
              slot
            } else {
              0
            },
            source,
          },
          error: None,
        }
      }
      Pointer(pointer) =>
        {
          ..view,
          json_evidence: {
            ..state,
            pointer,
            table: None,
            selected: [],
            query: "",
            lens: None,
            cohort: None,
            pairs: None,
          },
          error: None,
        }
      Explore => {
        guard state.source is Some(source) else {
          fail("Choose a loaded JSON source first.")
        }
        let table = json_evidence_table(source, state.pointer)
        {
          ..view,
          json_evidence: {
            ..state,
            table: Some(table),
            selected: [],
            query: "",
            lens: None,
            cohort: None,
            pairs: None,
          },
          error: None,
        }
      }
      Search(query) => { ..view, json_evidence: { ..state, query, }, }
      LensPointer(lens_pointer) =>
        {
          ..view,
          json_evidence: { ..state, lens_pointer, lens: None, },
          error: None,
        }
      ExploreLens => {
        let lens = json_evidence_lens(state)
        { ..view, json_evidence: { ..state, lens: Some(lens), }, error: None, }
      }
      SelectLens(kind) => {
        guard state.table is Some(_) &&
          state.lens is Some(lens) &&
          lens.pointer == state.lens_pointer else {
          fail("Inspect a current nested field before selecting its records.")
        }
        let selected = json_evidence_lens_selection(lens, kind)
        {
          ..view,
          json_evidence: { ..state, selected, query: "", },
          error: None,
        }
      }
      CohortField(index, value) => {
        let draft = state.cohort_draft
        let cohort_draft = match index {
          0 => { ..draft, first_pointer: value, }
          1 => { ..draft, first_value: value, }
          2 => { ..draft, second_pointer: value, }
          3 => { ..draft, second_value: value, }
          _ => draft
        }
        {
          ..view,
          json_evidence: { ..state, cohort_draft, cohort: None, },
          error: None,
        }
      }
      CohortAny(any) =>
        {
          ..view,
          json_evidence: {
            ..state,
            cohort_draft: { ..state.cohort_draft, any, },
            cohort: None,
          },
          error: None,
        }
      PreviewCohort => {
        let cohort = json_evidence_cohort(state)
        {
          ..view,
          json_evidence: { ..state, cohort: Some(cohort), },
          error: None,
        }
      }
      SelectCohort(status) => {
        guard state.table is Some(_) && state.cohort is Some(cohort) else {
          fail("Preview a current JSON cohort before replacing selection.")
        }
        let selected = json_evidence_cohort_selection(cohort, status)
        {
          ..view,
          json_evidence: { ..state, selected, query: "", },
          error: None,
        }
      }
      PairPointer(index, pointer) => {
        let state = match index {
          0 => { ..state, pair_first_pointer: pointer, pairs: None, }
          1 => { ..state, pair_second_pointer: pointer, pairs: None, }
          _ => state
        }
        { ..view, json_evidence: state, error: None, }
      }
      PreviewPairs => {
        let pairs = json_evidence_pairs(state)
        {
          ..view,
          json_evidence: { ..state, pairs: Some(pairs), },
          error: None,
        }
      }
      SelectPair(number) => {
        guard state.table is Some(_) &&
          state.pairs is Some(pairs) &&
          pairs.first_pointer == state.pair_first_pointer &&
          pairs.second_pointer == state.pair_second_pointer else {
          fail(
            "Preview the current two fields before selecting an observed pair.",
          )
        }
        let selected = json_evidence_pair_selection(pairs, number)
        {
          ..view,
          json_evidence: { ..state, selected, query: "", },
          error: None,
        }
      }
      Toggle(number) => {
        guard state.table is Some(table) &&
          table.rows.any(row => row.record_number == number) else {
          return (@rabbita.none, view)
        }
        {
          ..view,
          json_evidence: {
            ..state,
            selected: csv_toggle(state.selected, number),
          },
        }
      }
      SelectCoverage(column, kind) => {
        guard state.table is Some(table) else {
          fail(
            "Explore a current JSON capture before selecting field coverage.",
          )
        }
        let selected = json_evidence_coverage_selection(table, column, kind)
        {
          ..view,
          json_evidence: { ..state, selected, query: "", },
          error: None,
        }
      }
      SelectMatching => {
        let selected = state.selected.copy()
        for row in json_evidence_matches(state) {
          if !selected.contains(row.record_number) {
            selected.push(row.record_number)
          }
        }
        { ..view, json_evidence: { ..state, selected, }, }
      }
      Clear => { ..view, json_evidence: { ..state, selected: [], }, }
      Download => {
        let error = json_evidence_download(json_evidence_export(view))
        { ..view, error: if error.is_empty() { None } else { Some(error) }, }
      }
      CsvFields(csv_fields) =>
        { ..view, json_evidence: { ..state, csv_fields, }, error: None, }
      DownloadCsv => {
        let csv = json_evidence_csv(view)
        let error = json_evidence_csv_download(csv.text)
        { ..view, error: if error.is_empty() { None } else { Some(error) }, }
      }
      CompareSource(compare_slot) =>
        {
          ..view,
          json_evidence: {
            ..state,
            compare_slot,
            compare_source: view.draft.sources.get(compare_slot - 1),
          },
          error: None,
        }
      CompareLines(compare_lines) =>
        { ..view, json_evidence: { ..state, compare_lines, }, error: None, }
      CompareField(index, value) => {
        let state = match index {
          0 => { ..state, compare_pointer: value, }
          1 => { ..state, compare_key: value, }
          2 => { ..state, compare_fields: value, }
          _ => state
        }
        { ..view, json_evidence: state, error: None, }
      }
      DownloadComparison => {
        let comparison = json_evidence_comparison(view)
        let error = json_evidence_compare_download(comparison.text)
        { ..view, error: if error.is_empty() { None } else { Some(error) }, }
      }
      DownloadNdjson => {
        let error = json_evidence_ndjson_download(json_evidence_ndjson(view))
        { ..view, error: if error.is_empty() { None } else { Some(error) }, }
      }
      Add => {
        guard !json_evidence_selected(state).is_empty() else {
          fail("Select at least one JSON record to add to the brief.")
        }
        let content = json_evidence_export(view)
        let hex = brief_text_hex(content)
        guard view.draft.sources.length() < 8 &&
          hex.length() <= 65536 &&
          view.draft.sources.fold(init=hex.length(), (total, source) => {
            total + source.content_hex.length()
          }) <=
          262144 else {
          fail(
            "The extract must fit one available source slot, 32 KiB per source and 128 KiB total. Select fewer records or download it separately.",
          )
        }
        let source = state.source.unwrap()
        let capture : BriefInputSource = {
          name: "json-evidence-extract.json",
          origin: "Selected JSON records from loaded source slot " +
          state.slot.to_string() +
          ": " +
          source.name +
          " at " +
          (if state.table is Some(table) && table.format == "jsonl" {
            "physical JSONL source lines"
          } else if state.pointer.is_empty() {
            "(root)"
          } else {
            state.pointer
          }),
          captured_at: brief_now(),
          kind: "pasted-text",
          content_hex: hex,
        }
        {
          ..brief_edited(view, {
            ..view.draft,
            sources: view.draft.sources + [capture],
          }),
          json_evidence: { ..state, selected: [], },
        }
      }
    }
  } catch {
    error => { ..view, error: Some(evidence_message(error)), }
  }
  (@rabbita.none, next)
}
