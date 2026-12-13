///|
let http_fixture_old : Ref[@js.Value] = Ref(web_global("undefined"))

///|
let http_fixture_log : Array[Json] = []

///|
let http_fixture_pending : Array[(@js.Value, @js.Value)] = []

///|
fn http_fixture_body(options : @js.Value) -> Json raise {
  if !web_defined(options) {
    return @json.null
  }
  let data : @js.Value = options.get_with_string("body")
  if !web_defined(data) {
    return @json.null
  }
  if data.is_string() {
    return @json.parse(data.to_string())
  }
  let bytes : FixedArray[Byte] = data.cast()
  @json.parse(@utf8.decode(Bytes::from_array(bytes)))
}

///|
fn http_fixture_url(path : @js.Value) -> @js.Value {
  @js.globalThis.new_with_string("URL", [path, web("http://localhost.test/")])
}

///|
fn[T] http_fixture_begin(request : T) -> Unit {
  http_fixture_log.clear()
  http_fixture_pending.clear()
  http_fixture_old.val = web_global("fetch")
  @js.globalThis.set_with_string("fetch", request)
}

///|
fn http_fixture_end() -> Unit {
  @js.globalThis.set_with_string("fetch", http_fixture_old.val)
  http_fixture_pending.clear()
}

///|
fn fixture_session(
  path : @js.Value,
  options : @js.Value,
  reject_config : Bool,
) -> @js.Value raise {
  let target = http_fixture_url(path)
  guard web_attr(target, "origin") == "http://localhost.test" else {
    fail("Unexpected fixture origin")
  }
  let url = web_attr(target, "pathname") + web_attr(target, "search")
  let body = http_fixture_body(options)
  http_fixture_log.push({ "url": url, "body": body })
  if url.has_suffix("/config") && reject_config {
    return @js.globalThis.new_with_string("Response", [
      web("fixture config rejected"),
      @js.Value::from_json({ "status": 500 }),
    ])
  }
  let summary : Map[String, Json] = {
    "session_key": "cowork:fixture",
    "session_id": "fixture",
    "title": "Fixture",
    "updated_at": 1,
    "state": "ready",
    "cwd": "/trusted/book",
    "has_plan_mode": false,
  }
  if body is { "model": model, .. } {
    summary["model_override"] = model
  }
  let reply : Json = { "session": { "session": Json(summary), "messages": [] } }
  @js.globalThis.new_with_string("Response", [
    web(reply.stringify()),
    @js.Value::from_json({ "headers": { "Content-Type": "application/json" } }),
  ])
}

///|
/// Independent decoder only accepts the fully quoted CRLF records emitted
/// by join preview. Fail when a quote or delimiter is missing.
fn parse_test_csv(source : BriefInputSource) -> CsvIntake raise {
  let text = brief_source_preview(source.content_hex)
  let rows : Array[Array[String]] = []
  let mut row : Array[String] = []
  let mut at = 0
  while at < text.length() {
    guard text.at(at).to_int() == 34 else { fail("Unquoted field") }
    at += 1
    let cell = StringBuilder()
    while true {
      guard text[at:].find("\"") is Some(index) else { fail("Unclosed field") }
      cell.write_string(text[at:at + index].to_owned())
      at += index + 1
      if !text[at:].has_prefix("\"") {
        break
      }
      at += 1
      cell.write_char('"')
    }
    row.push(cell.to_string())
    if text[at:].has_prefix(",") {
      at += 1
    } else if text[at:].has_prefix("\r\n") {
      at += 2
      rows.push(row)
      row = []
    } else {
      fail("Expected CSV delimiter")
    }
  }
  guard row.is_empty() && rows.get(0) is Some(columns) else {
    fail("Incomplete CSV")
  }
  let data : Array[CsvRow] = [
    for i in 1..<rows.length() => { record_number: i + 1, values: rows[i], }
  ]
  { source, columns, rows: data, total_count: data.length(), }
}

///|
fn simulated_csv(path : String, body : Json) -> Json raise {
  http_fixture_log.push({ "path": path, "body": body })
  guard body is { "source": raw, .. } else { fail("Missing CSV source") }
  let source : BriefInputSource = @json.from_json(raw)
  let table = parse_test_csv(source)
  if path == "/api/v1/briefs/csv/intake" {
    guard body is { "query": "", "column_number": Number(0, ..), .. } else {
      fail("Complete intake required")
    }
    return Json(table)
  }
  guard path == "/api/v1/briefs/csv/select" &&
    body is { "column_numbers": cols, "record_numbers": records, .. } else {
    fail("Unexpected CSV route")
  }
  let fields : Array[Int32] = @json.from_json(cols)
  let selected : Array[Int32] = @json.from_json(records)
  let indexes = [
    for i in 0..<table.columns.length() if fields.contains(i + 1) => i
  ]
  let rows : Array[CsvRow] = [
    for row in table.rows if selected.contains(row.record_number) => {
      { ..row, values: indexes.map(i => row.values[i]), }
    }
  ]
  let selection : Json = {
    "contract_id": "moonfind.csv-selection.v1",
    "source_name": source.name,
    "source_digest": fixture_digest(source.content_hex),
    "source_row_count": table.total_count,
    "column_numbers": Json(indexes.map(i => i + 1)),
    "columns": Json(indexes.map(i => table.columns[i])),
    "rows": Json(rows),
  }
  [
    Json(source),
    {
      "name": "csv-selection.json",
      "origin": "Selected CSV records from " + source.name,
      "captured_at": source.captured_at,
      "kind": "pasted-text",
      "content_hex": brief_text_hex(selection.stringify()),
    },
  ]
}
