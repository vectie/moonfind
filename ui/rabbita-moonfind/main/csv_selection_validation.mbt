///|
// Synchronous SHA-256 of bounded original UTF-8 bytes for response binding.
// This uses no provider, Node API or new dependency; tested against Node crypto.
fn csv_source_digest(hex : String) -> String {
  guard hex.length() <= 65536 &&
    hex.iter().all(c => c.is_ascii_digit() || ('a' <= c && c <= 'f')) else {
    return ""
  }
  let bytes = @hex.decode(hex) catch { _ => return "" }
  "sha256:" + @hex.encode(Bytes::from_array(@crypto.sha256(bytes)))
}

///|
fn csv_validate_selection(
  view : BriefView,
  sources : Array[BriefInputSource],
) -> Unit raise {
  guard view.csv.intake is Some(intake) &&
    sources.length() == 2 &&
    sources[0] == intake.source else {
    fail("CSV selection reply does not match the current source.")
  }
  guard view.csv.selected.all(number => {
      intake.rows.any(row => row.record_number == number)
    }) &&
    view.csv.columns.all(number => {
      number >= 1 && number <= intake.columns.length()
    }) else {
    fail("CSV projection refers to a changed source record or column.")
  }
  let companion = sources[1]
  guard companion.name == "csv-selection.json" &&
    companion.origin == "Selected CSV records from " + intake.source.name &&
    companion.captured_at == intake.source.captured_at &&
    companion.kind == "pasted-text" &&
    companion.content_hex.length() <= 65536 &&
    !csv_source_digest(companion.content_hex).is_empty() else {
    fail(
      "CSV selection companion metadata or bytes do not match the requested projection.",
    )
  }
  let payload = @json.parse(brief_source_preview(companion.content_hex))
  let selection : CsvSelection = @json.from_json(payload)
  let positions = Array::makei(intake.columns.length(), i => i).filter(i => {
    view.csv.columns.contains(i + 1)
  })
  let rows = intake.rows
    .filter(row => view.csv.selected.contains(row.record_number))
    .map(row => CsvRow::{
      record_number: row.record_number,
      values: positions.map(i => row.values[i]),
    })
  let expected : Json = {
    "contract_id": "moonfind.csv-selection.v1",
    "source_name": Json(intake.source.name),
    "source_digest": Json(csv_source_digest(intake.source.content_hex)),
    "source_row_count": Json(intake.total_count),
    "column_numbers": Json(positions.map(i => i + 1)),
    "columns": Json(positions.map(i => intake.columns[i])),
    "rows": Json(rows),
  }
  guard payload == expected &&
    !positions.is_empty() &&
    !rows.is_empty() &&
    selection.contract_id == "moonfind.csv-selection.v1" &&
    selection.source_name == intake.source.name &&
    selection.source_digest == csv_source_digest(intake.source.content_hex) &&
    selection.source_row_count == intake.total_count &&
    selection.column_numbers == positions.map(i => i + 1) &&
    selection.columns == positions.map(i => intake.columns[i]) &&
    selection.rows == rows else {
    fail(
      "CSV selection companion does not match the exact requested source, rows and columns. Your selections are unchanged.",
    )
  }
}
