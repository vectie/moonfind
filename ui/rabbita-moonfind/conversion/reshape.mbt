///|
fn append_tables(inputs : Array[Input], raw : Json) -> Bundle raise {
  let plan = exact(raw, ["contract_id", "columns", "sources"])
  guard plan["contract_id"] == Json("moonfind.csv-append-plan.v1") &&
    pretty(raw).length() <= 16384 else {
    fail("Use a CSV append plan up to 16 KiB")
  }
  let specs = entries(plan["sources"], 2, 8)
  guard specs.length() == inputs.length() else {
    fail("Choose 2–8 inputs with one mapping each")
  }
  let headers = entries(plan["columns"], 1, 30).map(v => text(v, 512))
  let columns = ["source_id", "source_record", ..headers]
  let rows : Array[Row] = []
  let sources : Array[Json] = []
  let mapping : Array[Array[Int32]] = []
  let files : Map[String, Bytes] = Map([])
  let ids : Set[String] = Set([])
  for i, data in inputs {
    ignore(text(Json(data.name), 512))
    guard basename(data.name) == data.name &&
      data.name.to_lower().has_suffix(".csv") else {
      fail("Input name must be a CSV basename")
    }
    let spec = exact(specs[i], [
      "id", "mapping", "origin", "captured_at", "restrictions", "access",
    ])
    source_check(spec)
    let id = text(spec["id"], 80)
    guard !ids.contains(id) else { fail("Duplicate source id") }
    ids.insert(id)
    let table = parse_csv(data.bytes)
    let names : Array[String] = @json.from_json(spec["mapping"])
    guard names.length() == headers.length() &&
      Set::from_array(names).length() == names.length() else {
      fail("Map each output to a distinct existing column")
    }
    let positions = names.map(col => table.index(col))
    guard rows.length() + table.rows.length() <= 512 else {
      fail("Appended output exceeds 512 records")
    }
    let name = "source-\{i+1}.csv"
    files[name] = data.bytes
    let unused = table.columns.filter(c => !names.contains(c))
    sources.push(
      merge(specs[i], {
        "original_name": data.name,
        "retained_file": name,
        "digest": digest(data.bytes),
        "bytes": data.bytes.length(),
        "columns": Json(table.columns),
        "data_records": table.rows.length(),
        "unused_columns": Json(unused),
      }),
    )
    for row in table.rows {
      let number = rows.length() + 2
      rows.push({
        record_number: number,
        values: [
          id,
          row.record_number.to_string(),
          ..positions.map(p => row.values[p]),
        ],
      })
      mapping.push([number, i + 1, row.record_number])
    }
  }
  guard !rows.is_empty() else { fail("Append produces no data records") }
  let output = checked_csv({ columns, rows, })
  let derived = merge(
    {
      "file": "appended.csv",
      "digest": digest(output),
      "bytes": output.length(),
    },
    { "columns": Json(columns), "data_records": rows.length() },
  )
  let provenance : Json = {
    "contract_id": "moonfind.csv-append-provenance.v1",
    "sources": Json(sources),
    "plan": raw,
    "derived": derived,
    "row_map_columns": ["output_record", "source_number", "source_record"],
    "row_map": Json(mapping),
    "policies": policies("append"),
  }
  finish_bundle("append", files, "appended.csv", output, provenance)
  let preview : Json = {
    "contract_id": "moonfind.csv-append-preview.v1",
    "columns": Json(columns),
    "rows": Json(rows),
    "output_count": rows.length(),
    "sources": Json(sources),
    "policies": policies("append"),
    "limitations": limitations("append"),
  }
  { files, preview, }
}

///|
fn pivot(data : Input, raw : Json) -> Bundle raise {
  let (table, plan) = source_csv("pivot", data, raw, [
    "row_column", "column_column", "value_column", "duplicate_policy",
  ])
  let ri = table.index(string_value(plan["row_column"]))
  let ci = table.index(string_value(plan["column_column"]))
  let vi = table.index(string_value(plan["value_column"]))
  guard ri != ci && ri != vi && ci != vi else {
    fail("Choose three distinct exact existing headers")
  }
  let policy = string_value(plan["duplicate_policy"])
  guard policy is ("error" | "first" | "last") else {
    fail("Duplicate policy must be error, first or last")
  }
  let keys : Array[String] = []
  let headers : Array[String] = []
  let cells : Map[(String, String), Array[Int32]] = Map([])
  for row in table.rows {
    let r = row.values[ri]
    let c = row.values[ci]
    guard !trimmed(c).is_empty() else {
      fail("Pivot column values must be nonblank")
    }
    if !keys.contains(r) {
      keys.push(r)
    }
    if !headers.contains(c) {
      headers.push(c)
    }
    guard headers.length() <= 31 else { fail("Pivot exceeds 31 value columns") }
    if cells.get((r, c)) is Some(records) {
      guard policy != "error" else {
        fail("Duplicate cell at source record \{row.record_number}")
      }
      records.push(row.record_number)
    } else {
      cells[(r, c)] = [row.record_number]
    }
  }
  guard !keys.is_empty() else { fail("No data records to pivot") }
  let columns = [table.columns[ri], ..headers]
  let mapping : Array[Json] = []
  let rows : Array[Row] = []
  for i, r in keys {
    let values = [r]
    for j, c in headers {
      if cells.get((r, c)) is Some(records) {
        let n = if policy == "last" {
          records[records.length() - 1]
        } else {
          records[0]
        }
        mapping.push({
          "output_record": i + 2,
          "output_column": j + 2,
          "source_records": Json(records),
          "selected_record": n,
        })
        values.push(table.rows[n - 2].values[vi])
      } else {
        values.push("")
      }
    }
    rows.push({ record_number: i + 2, values, })
  }
  let output = checked_csv({ columns, rows, })
  let source = merge(plan["source"], {
    "file": "source.csv",
    "digest": digest(data.bytes),
  })
  let provenance : Json = {
    "contract_id": "moonfind.csv-pivot-provenance.v1",
    "source": source,
    "plan": raw,
    "output": { "file": "pivoted.csv", "digest": digest(output) },
    "cells": Json(mapping),
    "missing_cell": "Empty string; absence is distinguished by no provenance cell entry",
    "order": "First appearance of row and column values; exact text matching; no numeric conversion",
  }
  let files = { "source.csv": data.bytes }
  finish_bundle("pivot", files, "pivoted.csv", output, provenance)
  let preview : Json = {
    "columns": Json(columns),
    "rows": Json(rows),
    "output_count": rows.length(),
    "duplicate_policy": policy,
    "cell_mapping": Json(mapping),
  }
  { files, preview, }
}

///|
fn chosen_columns(table : Table, raw : Json, min : Int32) -> Array[Int32] raise {
  let names : Array[String] = @json.from_json(raw)
  let indexes = [ for i, c in table.columns if names.contains(c) => i ]
  guard indexes.length() >= min && names.length() == indexes.length() else {
    fail("Choose unique exact existing headers")
  }
  indexes
}

///|
fn unpivot(data : Input, raw : Json) -> Bundle raise {
  let (table, plan) = source_csv("unpivot", data, raw, [
    "context_columns", "question_columns", "record_numbers", "empty_policy",
  ])
  let context = chosen_columns(table, plan["context_columns"], 0)
  let questions = chosen_columns(table, plan["question_columns"], 1)
  guard context.length() <= 28 &&
    !context.iter().any(i => questions.contains(i)) else {
    fail("Choose at most 28 context fields without overlap")
  }
  let selected = select_records(table, plan["record_numbers"])
  let count = selected.length() * questions.length()
  guard count <= 512 else { fail("Expansion exceeds 512 records") }
  let policy = string_value(plan["empty_policy"])
  guard policy is ("keep" | "omit-empty") else {
    fail("Choose keep or omit-empty")
  }
  let columns = [
    "source_record",
    "source_column",
    ..context.map(i => "context:" + table.columns[i]),
    "question",
    "answer",
  ]
  let rows : Array[Row] = []
  let omitted : Array[Array[Int32]] = []
  let skipped : Array[Int32] = []
  let mapping : Array[Array[Int32]] = []
  let mut total = csv_bytes({ columns, rows, }).length()
  for row in table.rows {
    let n = row.record_number
    if !selected.contains(n) {
      skipped.push(n)
      continue
    }
    for j in questions {
      if policy == "omit-empty" && row.values[j].is_empty() {
        omitted.push([n, j + 1])
        continue
      }
      let values = [
        n.to_string(),
        (j + 1).to_string(),
        ..context.map(i => row.values[i]),
        table.columns[j],
        row.values[j],
      ]
      total += csv_bytes({ columns: values, rows: [], }).length()
      guard total <= 32768 else { fail("Expanded CSV exceeds 32 KiB") }
      let number = rows.length() + 2
      rows.push({ record_number: number, values, })
      mapping.push([number, n, j + 1])
    }
  }
  guard !rows.is_empty() else { fail("Selection produces no evidence rows") }
  let output = checked_csv({ columns, rows, })
  let source = merge(
    {
      "original_name": data.name,
      "retained_file": "source.csv",
      "bytes": data.bytes.length(),
      "digest": digest(data.bytes),
      "data_records": table.rows.length(),
      "columns": Json(table.columns),
    },
    plan["source"],
  )
  let derived = merge(descriptor("answers.csv", output), {
    "columns": Json(columns),
    "data_records": rows.length(),
  })
  let context_map : Array[Json] = [
    for i in context => {
      {
        "source_column": i + 1,
        "source_header": table.columns[i],
        "output_header": "context:" + table.columns[i],
      }
    }
  ]
  let unused : Array[Json] = [
    for i, name in table.columns if !context.contains(i) &&
    !questions.contains(i) => { "number": i + 1, "name": name }
  ]
  let policy_text = policies("unpivot", omit_empty=policy == "omit-empty")
  let common : Json = {
    "omitted_empty_cells": Json(omitted),
    "omitted_source_records": Json(skipped),
    "unused_source_columns": Json(unused),
    "policies": policy_text,
  }
  let provenance = merge(
    {
      "contract_id": "moonfind.csv-unpivot-provenance.v1",
      "source": source,
      "derived": derived,
      "plan": raw,
      "context_mapping": Json(context_map),
      "row_map_columns": ["output_record", "source_record", "source_column"],
      "row_map": Json(mapping),
      "omitted_empty_cell_columns": ["source_record", "source_column"],
    },
    common,
  )
  let files = { "source.csv": data.bytes }
  finish_bundle("unpivot", files, "answers.csv", output, provenance)
  let preview = merge(
    merge(
      {
        "contract_id": "moonfind.csv-unpivot-preview.v1",
        "source": source,
        "columns": Json(columns),
        "candidate_cells": count,
        "output_count": rows.length(),
        "rows": Json(rows),
      },
      common,
    ),
    { "file_sizes": sizes(files), "limitations": limitations("unpivot") },
  )
  { files, preview, }
}
