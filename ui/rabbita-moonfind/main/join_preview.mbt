///|
priv struct JoinIndex {
  table : CsvIntake
  rows : Map[String, CsvRow]
  blanks : Int32
  duplicates : Int32
}

///|
fn join_index(input : String, key : Int32, side : String) -> JoinIndex raise {
  let table : CsvIntake = @json.from_json(@json.parse(input))
  guard !table.columns.is_empty() &&
    table.columns.length() <= 32 &&
    table.columns.iter().all(c => !web_trim(c).is_empty()) &&
    evidence_unique(table.columns) else {
    fail(side + " table must have unique nonblank headers. Import it again.")
  }
  guard table.rows.length() <= 512 && table.rows.length() == table.total_count else {
    fail(
      side +
      " snapshot must contain all source rows, up to 512. Import it again.",
    )
  }
  guard key >= 1 && key <= table.columns.length() else {
    fail("Choose an explicit " + side.to_lower() + " key column.")
  }
  let rows : Map[String, CsvRow] = Map([])
  let mut blanks = 0
  let mut duplicates = 0
  for i, row in table.rows {
    guard row.record_number == i + 2 &&
      row.values.length() == table.columns.length() else {
      fail(side + " row identity or shape changed. Import it again.")
    }
    let value = row.values[key - 1]
    if value.is_empty() {
      blanks += 1
    } else if rows.contains(value) {
      duplicates += 1
    } else {
      rows[value] = row
    }
  }
  { table, rows, blanks, duplicates, }
}

///|
fn quote_record(values : Array[String]) -> String {
  values
  .map(value => "\"" + value.replace_all(old="\"", new="\"\"") + "\"")
  .join(",") +
  "\r\n"
}

///|
fn joined_preview(
  left : JoinIndex,
  right : JoinIndex,
  left_key : Int32,
  right_key : Int32,
  mode : String,
  selected : String,
) -> Json raise {
  let fields : Array[Int32] = @json.from_json(@json.parse(selected))
  let indexes = [
    for i in 0..<right.table.columns.length() if fields.contains(i + 1) => i
  ]
  guard !fields.is_empty() && indexes.length() == fields.length() else {
    fail("Choose at least one existing right field to append, each once.")
  }
  guard mode == "inner" || mode == "left" else {
    fail("Choose an inner or left join.")
  }
  let matched = left.table.rows
    .filter(row => right.rows.contains(row.values[left_key - 1]))
    .length()
  let unmatched_right = right.table.rows
    .filter(row => !left.rows.contains(row.values[right_key - 1]))
    .length()
  let columns : Array[String] = []
  let rows : Array[CsvRow] = []
  let mut text = ""
  let mut issue = ""
  if right.duplicates > 0 {
    issue = "Right key has duplicate nonempty values. Resolve them in the source and import again; no arbitrary first match or many-to-many expansion is allowed."
  } else if left.table.columns.length() + indexes.length() + 2 > 32 {
    issue = "Joined CSV exceeds 32 columns including two source-record columns. Choose fewer appended right fields or a narrower left table."
  } else {
    columns.push("left_source_record")
    columns.push("right_source_record")
    for i, name in left.table.columns {
      columns.push("left " + (i + 1).to_string() + ": " + name)
    }
    for i in indexes {
      columns.push(
        "right " + (i + 1).to_string() + ": " + right.table.columns[i],
      )
    }
    let out = StringBuilder()
    let header = quote_record(columns)
    out.write_string(header)
    let mut size = @utf8.encode(header).length()
    for row in left.table.rows {
      let found = right.rows.get(row.values[left_key - 1])
      if found is None && mode == "inner" {
        continue
      }
      let values = [
        row.record_number.to_string(),
        found.map(x => x.record_number.to_string()).unwrap_or(""),
        ..row.values,
      ]
      for i in indexes {
        values.push(found.map(x => x.values[i]).unwrap_or(""))
      }
      let line = quote_record(values)
      size += @utf8.encode(line).length()
      if size > 32768 {
        break
      }
      rows.push({ record_number: rows.length() + 2, values, })
      out.write_string(line)
    }
    if size > 32768 {
      issue = "Joined CSV exceeds the existing 32 KiB intake limit. Use smaller input tables."
      rows.clear()
    } else {
      text = out.to_string()
    }
  }
  {
    "preview": {
      "columns": Json(columns),
      "rows": Json(rows),
      "text": text,
      "matched": matched,
      "unmatched_left": left.table.rows.length() - matched,
      "unmatched_right": unmatched_right,
      "empty_left": left.blanks,
      "empty_right": right.blanks,
      "duplicate_left": left.duplicates,
      "duplicate_right": right.duplicates,
      "issue": issue,
    },
  }
}
