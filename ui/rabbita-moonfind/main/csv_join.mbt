///|
#derive(Debug, Eq, FromJson)
struct CsvJoinPreview {
  columns : Array[String]
  rows : Array[CsvRow]
  text : String
  matched : Int32
  unmatched_left : Int32
  unmatched_right : Int32
  empty_left : Int32
  empty_right : Int32
  duplicate_left : Int32
  duplicate_right : Int32
  issue : String
}

///|
struct CsvJoinOutput {
  source : BriefInputSource
  left : BriefInputSource
  right : BriefInputSource
  provenance : String
  preview : CsvJoinPreview
}

///|
struct CsvJoinView {
  left : CsvIntake?
  right : CsvIntake?
  left_key : Int32
  right_key : Int32
  right_fields : Array[Int32]
  mode : String
  pending_output : CsvJoinOutput?
  adopted : CsvJoinOutput?
}

///|
enum CsvJoinMsg {
  PinLeft
  PinRight
  LeftKey(Int32)
  RightKey(Int32)
  Mode(String)
  ToggleRightField(Int32, Int32)
  Clear
  UseJoined
  Joined(Int32, Result[Json, Error])
}

///|
fn empty_csv_join() -> CsvJoinView {
  {
    left: None,
    right: None,
    left_key: 0,
    right_key: 0,
    right_fields: [],
    mode: "inner",
    pending_output: None,
    adopted: None,
  }
}

///|
// Consume complete native CsvIntake snapshots, never a second CSV parser.
// Keys remain exact decoded strings: no trimming, case folding or coercion.
fn csv_join_preview_text(
  left_json : String,
  right_json : String,
  left_key : Int32,
  right_key : Int32,
  mode : String,
  right_fields_json : String,
) -> String {
  evidence_result(() => {
    joined_preview(
      join_index(left_json, left_key, "Left"),
      join_index(right_json, right_key, "Right"),
      left_key,
      right_key,
      mode,
      right_fields_json,
    )
  })
}

///|
fn csv_join_preview(state : CsvJoinView) -> CsvJoinPreview raise {
  guard state.left is Some(left) && state.right is Some(right) else {
    fail("Pin a left and a right table from the current CSV explorer.")
  }
  match
    @json.parse(
      csv_join_preview_text(
        left.to_json().stringify(),
        right.to_json().stringify(),
        state.left_key,
        state.right_key,
        state.mode,
        Json(state.right_fields).stringify(),
      ),
    ) {
    { "preview": preview, .. } => @json.from_json(preview)
    { "error": String(message), .. } => fail(message)
    _ => fail("Join preview could not be prepared.")
  }
}

///|
fn csv_join_output(state : CsvJoinView) -> CsvJoinOutput raise {
  let preview = csv_join_preview(state)
  guard preview.issue.is_empty() else { fail(preview.issue) }
  let left = state.left.unwrap()
  let right = state.right.unwrap()
  let provenance = "Local exact-text CSV join\n" +
    "Join: " +
    state.mode +
    "; empty keys never match; duplicate nonempty right keys rejected.\n" +
    "Left key column: \{state.left_key} " +
    Json(left.columns[state.left_key - 1]).stringify() +
    "\n" +
    "Right key column: \{state.right_key} " +
    Json(right.columns[state.right_key - 1]).stringify() +
    "\n" +
    "Appended right column positions: " +
    Json(
      Array::makei(right.columns.length(), i => i + 1).filter(number => {
        state.right_fields.contains(number)
      }),
    ).stringify() +
    "\n" +
    "Source record 1 is each original header; multiline cells remain one record.\n" +
    "Joined rows retain left_source_record and right_source_record; an empty right locator means unmatched, not a blank matched value.\n" +
    "Matched left rows: \{preview.matched}; unmatched left: \{preview.unmatched_left}; unmatched right: \{preview.unmatched_right}.\n" +
    "Empty left keys: \{preview.empty_left}; empty right keys: \{preview.empty_right}; repeated left key rows: \{preview.duplicate_left}.\n" +
    "Values preserve lexical text. No evidence verification, fuzzy matching or numeric normalization.\n"
  {
    source: {
      name: "joined-evidence.csv",
      origin: "Locally joined CSV; full originals and csv-join-lineage.txt are retained when selected rows are added to the brief",
      captured_at: brief_now(),
      kind: "pasted-text",
      content_hex: brief_text_hex(preview.text),
    },
    left: left.source,
    right: right.source,
    provenance,
    preview,
  }
}

///|
// Build source-slot locators only at selection time, so draft edits before then
// cannot cause the lineage companion to point at the wrong original sources.
fn csv_join_retained(view : BriefView) -> Array[BriefInputSource] raise {
  guard view.csv_join.adopted is Some(output) else { return [] }
  guard view.csv.intake is Some(intake) && intake.source == output.source else {
    fail("Joined source changed. Import or create the joined table again.")
  }
  let first = view.draft.sources.length() + 1
  let metadata = fn(source : BriefInputSource) {
    (
      {
        "name": Json(source.name),
        "origin": Json(source.origin),
        "captured_at": Json(source.captured_at),
        "byte_count": Json(source.content_hex.length() / 2),
      } : Json).stringify()
  }
  let text = output.provenance +
    "Left original: source slot \{first}: " +
    metadata(output.left) +
    "\n" +
    "Right original: source slot \{first + 1}: " +
    metadata(output.right) +
    "\n" +
    "This lineage: source slot \{first + 2}. Complete joined CSV: source slot \{first + 3}. Selection: source slot \{first + 4}.\n" +
    "The saved dossier snapshot records byte digests for these exact sources. Removing or reordering sources invalidates these slot references.\n"
  let hex = brief_text_hex(text)
  guard hex.length() <= 65536 else { fail("Join lineage exceeds 32 KiB.") }
  [
    output.left,
    output.right,
    {
      name: "csv-join-lineage.txt",
      origin: "Local join lineage for joined-evidence.csv",
      captured_at: output.source.captured_at,
      kind: "pasted-text",
      content_hex: hex,
    },
  ]
}

///|
fn update_csv_join(
  emit : @rabbita.Emit[Msg],
  action : CsvJoinMsg,
  view : BriefView,
) -> (@rabbita.Cmd, BriefView) {
  if action is ToggleRightField(generation, _) && generation != view.generation {
    return (@rabbita.none, view)
  }
  if view.pending && view.csv_join.pending_output is Some(_) {
    match action {
      ToggleRightField(_, number) =>
        return update_csv_join(
          emit,
          ToggleRightField(view.generation + 1, number),
          csv_join_cancel(view),
        )
      PinLeft | PinRight | LeftKey(_) | RightKey(_) | Mode(_) | Clear =>
        return update_csv_join(emit, action, csv_join_cancel(view))
      _ => ()
    }
  }
  match action {
    Joined(generation, _) if generation != view.generation ||
      !view.pending ||
      view.csv_join.pending_output is None => (@rabbita.none, view)
    Joined(_, result) =>
      try {
        let payload = match result {
          Ok(payload) => payload
          Err(error) => fail("\{error}")
        }
        if brief_reply_error(payload) is Some(message) {
          fail(message)
        }
        let intake : CsvIntake = @json.from_json(payload)
        let output = view.csv_join.pending_output.unwrap()
        guard intake.source == output.source &&
          intake.columns == output.preview.columns &&
          intake.rows == output.preview.rows &&
          intake.total_count == output.preview.rows.length() else {
          fail(
            "Host returned a different joined table. Your original snapshots are unchanged; try again.",
          )
        }
        (
          @rabbita.none,
          {
            ..view,
            pending: false,
            error: None,
            csv: {
              ..empty_csv_view(),
              intake: Some(intake),
              columns: Array::makei(intake.columns.length(), i => i + 1),
            },
            csv_join: {
              ..view.csv_join,
              pending_output: None,
              adopted: Some(output),
            },
          },
        )
      } catch {
        error =>
          (
            @rabbita.none,
            {
              ..view,
              pending: false,
              error: Some("\{error}"),
              csv_join: { ..view.csv_join, pending_output: None, },
            },
          )
      }
    _ if view.pending => (@rabbita.none, view)
    PinLeft | PinRight => {
      guard view.csv.intake is Some(intake) else {
        return (
          @rabbita.none,
          { ..view, error: Some("Import a CSV table first."), },
        )
      }
      guard view.csv_join.adopted is None else {
        return (
          @rabbita.none,
          {
            ..view,
            error: Some(
              "Import an original CSV before pinning. Chained joins are not supported.",
            ),
          },
        )
      }
      let state = match action {
        PinLeft => { ..view.csv_join, left: Some(intake), left_key: 0, }
        _ =>
          {
            ..view.csv_join,
            right: Some(intake),
            right_key: 0,
            right_fields: Array::makei(intake.columns.length(), i => i + 1),
          }
      }
      (
        @rabbita.none,
        {
          ..view,
          generation: view.generation + 1,
          csv_join: state,
          error: None,
        },
      )
    }
    LeftKey(key) =>
      (
        @rabbita.none,
        { ..view, csv_join: { ..view.csv_join, left_key: key, }, error: None, },
      )
    RightKey(key) =>
      (
        @rabbita.none,
        { ..view, csv_join: { ..view.csv_join, right_key: key, }, error: None, },
      )
    ToggleRightField(_, number) => {
      guard view.csv_join.right is Some(right) &&
        number >= 1 &&
        number <= right.columns.length() else {
        return (@rabbita.none, view)
      }
      (
        @rabbita.none,
        {
          ..view,
          csv_join: {
            ..view.csv_join,
            right_fields: csv_toggle(view.csv_join.right_fields, number),
          },
          error: None,
        },
      )
    }
    Mode(mode) => {
      guard ["inner", "left"].contains(mode) else {
        return (@rabbita.none, view)
      }
      (
        @rabbita.none,
        { ..view, csv_join: { ..view.csv_join, mode, }, error: None, },
      )
    }
    Clear =>
      (
        @rabbita.none,
        {
          ..view,
          generation: view.generation + 1,
          csv_join: { ..empty_csv_join(), adopted: view.csv_join.adopted, },
          error: None,
        },
      )
    UseJoined =>
      try {
        let output = csv_join_output(view.csv_join)
        let generation = view.generation + 1
        (
          @http.post(product_api_url("/api/v1/briefs/csv/intake"))
          .with_json({
            "source": ToJson::to_json(output.source),
            "query": "",
            "column_number": 0,
          })
          .expect_json(
            emit.map(reply => BriefAction(CsvJoin(Joined(generation, reply)))),
          ),
          {
            ..view,
            generation,
            pending: true,
            error: None,
            csv_join: { ..view.csv_join, pending_output: Some(output), },
          },
        )
      } catch {
        error => (@rabbita.none, { ..view, error: Some("\{error}"), })
      }
  }
}

///|
fn csv_join_cancel(view : BriefView) -> BriefView {
  {
    ..view,
    generation: view.generation + 1,
    pending: false,
    csv_join: { ..view.csv_join, pending_output: None, },
  }
}
