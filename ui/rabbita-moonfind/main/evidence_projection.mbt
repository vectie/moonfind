///|
priv struct Projection {
  table : JsonEvidenceTable
  lenses : Array[JsonEvidenceLens]
}

///|
fn evidence_table_valid(table : JsonEvidenceTable) -> Bool {
  table.format is ("json-array" | "json-object" | "jsonl") &&
  table.rows.length() <= 512
}

///|
fn evidence_project(
  input : String,
  minimum : Int32,
  maximum : Int32,
  count_error : String,
  pointer_error : String,
  table_error : String,
) -> Projection raise {
  let responses : Array[String] = @json.from_json(@json.parse(input))
  guard responses.length() >= minimum && responses.length() <= maximum else {
    fail(count_error)
  }
  let mut table : JsonEvidenceTable? = None
  let lenses : Array[JsonEvidenceLens] = []
  for response in responses {
    let result = @json.parse(response)
    if result is { "error": String(error), .. } {
      fail(error)
    }
    guard result is { "table": raw, "lens": lens_json, .. } else {
      fail(pointer_error)
    }
    let current : JsonEvidenceTable = @json.from_json(raw)
    let lens : JsonEvidenceLens = @json.from_json(lens_json)
    guard !lens.pointer.is_empty() else { fail(pointer_error) }
    if table is None {
      table = Some(current)
    }
    guard evidence_table_valid(current) &&
      table == Some(current) &&
      lens.rows.length() == current.rows.length() else {
      fail(table_error)
    }
    for index, row in current.rows {
      let value = lens.rows[index]
      guard row.record_number == index + 1 &&
        value.record_number == row.record_number &&
        value.source_line == row.source_line &&
        value.record_pointer == row.pointer else {
        fail("Source record identity changed. Explore the source again.")
      }
      guard field_kinds.contains(value.kind) else {
        fail("Unsupported source field value.")
      }
    }
    lenses.push(lens)
  }
  { table: table.unwrap(), lenses, }
}

///|
fn evidence_selection(
  input : String,
  table : JsonEvidenceTable,
  format : String,
) -> Array[Int32] raise {
  let selected : Array[Int32] = @json.from_json(@json.parse(input))
  guard !selected.is_empty() &&
    selected.length() <= 512 &&
    selected.iter().all(n => n >= 1 && n <= table.rows.length()) else {
    fail(
      "Select at least one current JSON record before exporting " + format + ".",
    )
  }
  selected
}

///|
fn evidence_unique(fields : Array[String]) -> Bool {
  let seen : Map[String, Bool] = Map([])
  for field in fields {
    if seen.contains(field) {
      return false
    }
    seen[field] = true
  }
  true
}

///|
fn evidence_coverage(
  input : String,
  column : Int32,
  kind : String,
) -> Json raise {
  let table : JsonEvidenceTable = @json.from_json(@json.parse(input))
  guard evidence_table_valid(table) &&
    table.columns.length() <= 32 &&
    evidence_unique(table.columns) else {
    fail("Explore a current JSON or JSONL table first.")
  }
  for i, row in table.rows {
    guard row.record_number == i + 1 &&
      row.cells.length() == table.columns.length() else {
      fail("Evidence table changed; explore the source again.")
    }
    for cell in row.cells {
      guard field_kinds.contains(cell.kind) &&
        cell.kind != "empty-string" &&
        cell.kind != "blocked" else {
        fail("Evidence cell type is unavailable; explore the source again.")
      }
    }
  }
  let fields : Array[JsonEvidenceFieldCoverage] = []
  for i, field in table.columns {
    let kinds = table.rows.map(row => {
      let cell = row.cells[i]
      if cell.kind == "string" && cell.text.is_empty() {
        "empty-string"
      } else {
        cell.kind
      }
    })
    fields.push({
      field,
      column: i,
      total: table.rows.length(),
      buckets: evidence_buckets(kinds, false),
    })
  }
  let mut selected : Array[Int32] = []
  if column != -1 || kind != "" {
    guard fields.get(column) is Some(field) &&
      field.buckets.filter(b => b.kind == kind).get(0) is Some(bucket) else {
      fail("Choose a current field and coverage category.")
    }
    selected = bucket.records
  }
  { "fields": Json(fields), "selected": Json(selected) }
}

///|
fn project_csv(input : String, selection : String) -> Json raise {
  let projection = evidence_project(
    input, 1, 8, "Choose one to eight field pointers.", "Explore current fields before exporting CSV.",
    "Every CSV field must inspect the same current source records.",
  )
  let pointers = projection.lenses.map(l => l.pointer)
  guard evidence_unique(pointers) else {
    fail("Choose each field pointer once.")
  }
  let table = projection.table
  let selected = evidence_selection(selection, table, "CSV")
  let header = ["source_record", "source_line", "source_pointer"]
  for field in pointers {
    for suffix in [" value", " kind", " encoding"] {
      header.push(field + suffix)
    }
  }
  let rows = [header]
  let mut escaped_cells = 0
  for i, row in table.rows {
    if !selected.contains(row.record_number) {
      continue
    }
    let line = table.format == "jsonl"
    let cells = [
      row.record_number.to_string(),
      if line {
        row.source_line.to_string()
      } else {
        ""
      },
      if line {
        ""
      } else {
        row.pointer
      },
    ]
    for lens in projection.lenses {
      let value = lens.rows[i]
      let text = match value.kind {
        "missing" | "blocked" => ""
        "string" | "empty-string" => value.text
        _ => value.raw
      }
      let escaped = web_test(
        text, "^[\\u0000-\\u0020\\u007f-\\u009f]*[=+\\-@']|^[\\u0000-\\u001f\\u007f-\\u009f]",
      )
      if escaped {
        escaped_cells += 1
      }
      cells.push(if escaped { "'" + text } else { text })
      cells.push(value.kind)
      cells.push(if escaped { "apostrophe-prefix" } else { "literal" })
    }
    rows.push(cells)
  }
  let text = rows
    .map(row => {
      row.map(c => "\"" + c.replace_all(old="\"", new="\"\"") + "\"").join(",")
    })
    .join("\r\n") +
    "\r\n"
  guard @utf8.encode(text).length() <= 1048576 else {
    fail("Projected CSV exceeds 1 MiB. Choose fewer fields or records.")
  }
  {
    "csv": {
      "text": text,
      "record_count": rows.length() - 1,
      "field_count": pointers.length(),
      "escaped_cells": escaped_cells,
    },
  }
}

///|
fn project_ndjson(input : String, selection : String) -> Json raise {
  let table : JsonEvidenceTable = @json.from_json(@json.parse(input))
  guard evidence_table_valid(table) else {
    fail("Explore a current JSON or JSONL table before exporting NDJSON.")
  }
  let selected = evidence_selection(selection, table, "NDJSON")
  let lines = StringBuilder()
  let mut bytes = 0
  let mut count = 0
  for i, row in table.rows {
    guard row.record_number == i + 1 else {
      fail("JSON record identity changed. Explore the source again.")
    }
    if !selected.contains(row.record_number) {
      continue
    }
    bytes += @utf8.encode(row.raw).length()
    guard bytes <= 32768 else {
      fail("Selected source records exceed the 32 KiB evidence limit.")
    }
    guard evidence_token(row.raw).kind == "object" else {
      fail("Each NDJSON record must be a JSON object.")
    }
    let mut quoted = false
    let mut escaped = false
    for c in row.raw {
      if quoted {
        if escaped {
          escaped = false
        } else if c == '\\' {
          escaped = true
        } else if c == '"' {
          quoted = false
        }
      } else if c == '"' {
        quoted = true
      } else if c is (' ' | '\t' | '\r' | '\n') {
        continue
      }
      lines.write_char(c)
    }
    lines.write_char('\n')
    count += 1
  }
  { "text": lines.to_string(), "record_count": count }
}

///|
fn evidence_cohort(
  input : String,
  requested : String,
  any : Bool,
) -> Json raise {
  let count_error = "Use one or two field conditions."
  let projection = evidence_project(
    input, 1, 2, count_error, "Enter a field pointer for each condition.", "Conditions must inspect the same current source records.",
  )
  let wanted : Array[String] = @json.from_json(@json.parse(requested))
  guard wanted.length() == projection.lenses.length() else { fail(count_error) }
  let conditions : Array[JsonEvidenceCohortCondition] = []
  let tokens : Array[Token] = []
  for index, value in wanted {
    let label = "Condition " + (index + 1).to_string() + ": "
    guard value.length() <= 1024 else {
      fail(label + "use a scalar JSON literal up to 1,024 UTF-16 units.")
    }
    let token = evidence_token(value)
    guard token.kind != "array" && token.kind != "object" else {
      fail(
        label + "use a string, number, boolean or null, not an array or object.",
      )
    }
    conditions.push({
      pointer: projection.lenses[index].pointer,
      value: token.raw,
    })
    tokens.push(token)
  }
  let matched = []
  let excluded = []
  let unresolved = []
  let rows : Array[JsonEvidenceCohortRow] = []
  for index, record in projection.table.rows {
    let values = projection.lenses.map(l => l.rows[index])
    let results = [
      for i, value in values => {
        let token = tokens[i]
        let kind = if value.kind == "empty-string" {
          "string"
        } else {
          value.kind
        }
        if kind == "missing" || kind == "blocked" {
          kind
        } else if kind == token.kind &&
          (if kind == "string" {
            value.text == token.text
          } else {
            value.raw == token.raw
          }) {
          "match"
        } else {
          "no-match"
        }
      }
    ]
    let unknown = results.contains("missing") || results.contains("blocked")
    let status = if any && results.contains("match") {
      "match"
    } else if !any && results.contains("no-match") {
      "no-match"
    } else if unknown {
      "unresolved"
    } else if any {
      "no-match"
    } else {
      "match"
    }
    let group = match status {
      "match" => matched
      "no-match" => excluded
      _ => unresolved
    }
    group.push(record.record_number)
    rows.push({
      record_number: record.record_number,
      source_line: record.source_line,
      record_pointer: record.pointer,
      status,
      results,
      values,
    })
  }
  let cohort : JsonEvidenceCohort = {
    total: rows.length(),
    mode: if any {
      "any"
    } else {
      "all"
    },
    conditions,
    matched,
    excluded,
    unresolved,
    rows,
  }
  { "cohort": Json(cohort) }
}

///|
fn pair_category(row : JsonEvidenceLensRow) -> (JsonEvidencePairValue, Bool) {
  let kind = if row.kind == "empty-string" { "string" } else { row.kind }
  let display = match kind {
    "string" => Json(row.text).stringify()
    "missing" => "(missing path)"
    "blocked" => "(blocked path)"
    "array" | "object" => "(non-scalar " + kind + "; values not compared)"
    _ => row.raw
  }
  ({ kind, display, }, kind is ("number" | "boolean" | "string" | "null"))
}

///|
fn evidence_pairs(input : String) -> Json raise {
  let p = evidence_project(
    input, 2, 2, "Choose two field pointers.", "Enter both field pointers.", "Both fields must inspect the same current source records.",
  )
  let first_pointer = p.lenses[0].pointer
  let second_pointer = p.lenses[1].pointer
  guard first_pointer != second_pointer else {
    fail(
      "Choose two different field pointers. Use the nested-field lens for one field.",
    )
  }
  let groups : Array[JsonEvidencePairGroup] = []
  let pairs : Map[String, Int32] = Map([])
  let mut scalar_count = 0
  for i, row in p.table.rows {
    let values = p.lenses.map(l => l.rows[i])
    let (first, a) = pair_category(values[0])
    let (second, b) = pair_category(values[1])
    let key = Json([first, second]).stringify()
    let scalar = a && b
    if scalar {
      scalar_count += 1
    }
    let index = pairs.get(key).unwrap_or(groups.length())
    if index == groups.length() {
      pairs[key] = index
      groups.push({
        pair_number: index + 1,
        first,
        second,
        scalar,
        count: 0,
        records: [],
        rows: [],
      })
    }
    let group = groups[index]
    group.records.push(row.record_number)
    group.rows.push({
      record_number: row.record_number,
      source_line: row.source_line,
      record_pointer: row.pointer,
      values,
    })
    groups[index] = { ..group, count: group.count + 1, }
  }
  let total = p.table.rows.length()
  let result : JsonEvidencePairs = {
    first_pointer,
    second_pointer,
    total,
    scalar_count,
    gap_count: total - scalar_count,
    groups,
  }
  { "pairs": Json(result) }
}
