///|
fn recode(data : Input, raw : Json) -> Bundle raise {
  let (table, plan) = source_csv("recode", data, raw, [
    "column", "output_column", "mappings", "unmatched",
  ])
  let index = table.index(string_value(plan["column"]))
  let name = text(plan["output_column"], 256)
  let columns = [..table.columns, name]
  ignore(parse_csv(csv_bytes({ columns, rows: [], })))
  let unmatched = string_value(plan["unmatched"])
  guard unmatched is ("keep" | "empty" | "error") else {
    fail("Unmatched policy must be keep, empty or error")
  }
  let mapping : Map[String, String] = Map([])
  for entry in entries(plan["mappings"], 1, 512) {
    let item = exact(entry, ["from", "to"])
    let key = string_value(item["from"])
    guard !mapping.contains(key) else { fail("Duplicate mapping input") }
    mapping[key] = string_value(item["to"])
  }
  let rows : Array[Row] = []
  let changes : Array[Json] = []
  let mut count = 0
  let mut size = 0
  for row in table.rows {
    let original = row.values[index]
    let matched = mapping.contains(original)
    if matched {
      count += 1
    }
    guard matched || unmatched != "error" else {
      fail("Unmatched value at record \{row.record_number}")
    }
    let value = mapping
      .get(original)
      .unwrap_or(if unmatched == "keep" { original } else { "" })
    size += @utf8.encode(value).length()
    guard size <= 32768 else { fail("Recoded CSV exceeds 32 KiB") }
    changes.push({
      "record_number": row.record_number,
      "original": original,
      "value": value,
      "matched": matched,
    })
    rows.push({ ..row, values: [..row.values, value], })
  }
  let output = checked_csv({ columns, rows, })
  let source = merge(
    {
      "original_name": data.name,
      "digest": digest(data.bytes),
      "bytes": data.bytes.length(),
    },
    plan["source"],
  )
  let provenance : Json = {
    "contract_id": "moonfind.csv-recode-provenance.v1",
    "source": source,
    "plan": raw,
    "changes": Json(changes),
    "derived": descriptor("recoded.csv", output),
    "policies": policies("recode"),
  }
  let files = { "source.csv": data.bytes }
  finish_bundle("recode", files, "recoded.csv", output, provenance)
  let preview : Json = {
    "source": source,
    "columns": Json(columns),
    "rows": Json(rows),
    "changes": Json(changes),
    "matched_count": count,
    "unmatched_count": rows.length() - count,
    "policies": policies("recode"),
    "limitations": limitations("recode"),
  }
  { files, preview, }
}

///|
fn correct(data : Input, raw : Json) -> Bundle raise {
  let (table, plan) = source_csv("correct", data, raw, [
    "source_digest", "corrections",
  ])
  guard data.name.length() > 4 &&
    !data.name.contains("\\") &&
    !data.name.contains("\u{0}") else {
    fail("Choose a local CSV basename")
  }
  guard plan["source_digest"] == Json(digest(data.bytes)) else {
    fail("Source digest changed. Inspect the new source and review a new plan.")
  }
  let targets : Map[(Int32, Int32), (Int32, String)] = Map([])
  for i, item in entries(plan["corrections"], 1, 512) {
    let edit = exact(item, [
      "record_number", "column", "expected_old", "replacement",
    ])
    let n : Int32 = @json.from_json(edit["record_number"])
    let c = table.index(string_value(edit["column"]))
    guard n >= 2 && n <= table.rows.length() + 1 else {
      fail("Choose an existing data record")
    }
    guard !targets.contains((n, c)) else {
      fail("Duplicate correction target at record \{n}, column \{c+1}")
    }
    let old = string_value(edit["expected_old"])
    let value = string_value(edit["replacement"])
    guard old == table.rows[n - 2].values[c] else {
      fail("Expected old value mismatch at record \{n}, column \{c+1}")
    }
    guard old != value else {
      fail("Correction at record \{n}, column \{c+1} makes no change")
    }
    targets[(n, c)] = (i + 1, value)
  }
  let changes : Array[Json] = []
  let rows : Array[Row] = []
  for row in table.rows {
    let n = row.record_number
    let values = row.values.copy()
    for c, old in row.values {
      if targets.get((n, c)) is Some((i, value)) {
        values[c] = value
        changes.push({
          "plan_correction_number": i,
          "source_record_number": n,
          "derived_record_number": n,
          "column_number": c + 1,
          "column": table.columns[c],
          "old_value": old,
          "replacement": value,
        })
      }
    }
    rows.push({ ..row, values, })
  }
  let output = checked_csv({ ..table, rows, })
  let source = merge(
    {
      "original_name": data.name,
      "retained_file": "source.csv",
      "digest": digest(data.bytes),
      "bytes": data.bytes.length(),
    },
    plan["source"],
  )
  let derived : Json = {
    "file": "corrected.csv",
    "digest": digest(output),
    "bytes": output.length(),
  }
  let provenance : Json = {
    "contract_id": "moonfind.csv-correction-provenance.v1",
    "source": source,
    "derived": derived,
    "plan": raw,
    "plan_digest": digest(pretty(raw)),
    "columns": Json(table.columns),
    "data_record_count": rows.length(),
    "changes": Json(changes),
    "policies": policies("correct"),
  }
  let files = { "source.csv": data.bytes }
  finish_bundle("correct", files, "corrected.csv", output, provenance)
  let preview : Json = {
    "contract_id": "moonfind.csv-correction-preview.v1",
    "source": source,
    "derived": derived,
    "columns": Json(table.columns),
    "data_record_count": rows.length(),
    "correction_count": changes.length(),
    "changes": Json(changes),
    "rows": Json(rows),
    "policies": policies("correct"),
    "limitations": limitations("correct"),
  }
  { files, preview, }
}
