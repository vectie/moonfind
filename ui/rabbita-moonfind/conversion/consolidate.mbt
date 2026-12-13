///|
priv struct Group {
  keys : Array[String]
  empty : Bool
  members : Array[Row]
}

///|
fn conflicts(
  group : Group,
  columns : Array[String],
  indexes : Array[Int32],
) -> Array[Json] {
  let report : Array[Json] = []
  for i, name in columns {
    if indexes.contains(i) {
      continue
    }
    let values : Map[String, Array[Int32]] = Map([])
    for row in group.members {
      let key = row.values[i]
      if !values.contains(key) {
        values[key] = []
      }
      values[key].push(row.record_number)
    }
    if values.length() > 1 {
      let observed : Array[Json] = [
        for value, numbers in values => {
          { "value": value, "source_records": Json(numbers) }
        }
      ]
      report.push({ "column": name, "values": Json(observed) })
    }
  }
  report
}

///|
fn consolidate(data : Input, raw : Json) -> Bundle raise {
  let (table, plan) = source_csv("consolidate", data, raw, [
    "key_columns", "duplicate_policy", "empty_keys",
  ])
  let keys : Array[String] = @json.from_json(plan["key_columns"])
  let indexes = keys.map(name => table.index(name))
  guard !keys.is_empty() && Set::from_array(keys).length() == keys.length() else {
    fail("Choose distinct existing key columns")
  }
  let policy = string_value(plan["duplicate_policy"])
  let empty_policy = string_value(plan["empty_keys"])
  guard policy is ("keep-first" | "keep-last" | "error") else {
    fail("Duplicate policy must be keep-first, keep-last or error")
  }
  guard empty_policy is ("error" | "keep-separate") else {
    fail("Empty keys policy must be error or keep-separate")
  }
  let columns = [..table.columns, "consolidation_source_record"]
  ignore(parse_csv(csv_bytes({ columns, rows: [], })))
  let grouped : Map[String, Group] = Map([])
  let empty_keys : Array[Int32] = []
  for row in table.rows {
    let parts = indexes.map(i => row.values[i])
    let empty = parts.contains("")
    if empty {
      empty_keys.push(row.record_number)
    }
    let key = if empty {
      "record:\{row.record_number}"
    } else {
      Json(parts).stringify()
    }
    if !grouped.contains(key) {
      grouped[key] = { keys: parts, empty, members: [], }
    }
    grouped[key].members.push(row)
  }
  let duplicates = grouped.values().filter(g => g.members.length() > 1).count()
  let blockers : Array[String] = []
  if !empty_keys.is_empty() && empty_policy == "error" {
    blockers.push(
      "Empty key components at source records " +
      empty_keys.map(n => n.to_string()).join(", ") +
      "; choose keep-separate explicitly or repair a separate input copy",
    )
  }
  if duplicates > 0 && policy == "error" {
    blockers.push(
      "Duplicate keys in \{duplicates} groups; choose keep-first or keep-last explicitly, or repair a separate input copy",
    )
  }
  let ready = blockers.is_empty()
  let rows : Array[Row] = []
  let groups : Array[Json] = []
  let mut conflict_count = 0
  for _, group in grouped {
    let details = conflicts(group, table.columns, indexes)
    if !details.is_empty() {
      conflict_count += 1
    }
    let selected = group.members[if policy == "keep-last" {
        group.members.length() - 1
      } else {
        0
      }]
    let number = rows.length() + 2
    if ready {
      rows.push({
        record_number: number,
        values: [..selected.values, selected.record_number.to_string()],
      })
    }
    let numbers = group.members.map(m => m.record_number)
    let skipped = numbers.filter(n => ready && n != selected.record_number)
    groups.push({
      "key_values": Json(group.keys),
      "empty_key": group.empty,
      "source_records": Json(numbers),
      "conflicts": Json(details),
      "selected_source_record": if ready {
        Json(selected.record_number)
      } else {
        @json.null
      },
      "output_record": if ready {
        Json(number)
      } else {
        @json.null
      },
      "omitted_source_records": Json(skipped),
    })
  }
  let source = merge(
    {
      "original_name": data.name,
      "digest": digest(data.bytes),
      "bytes": data.bytes.length(),
    },
    plan["source"],
  )
  let files : Map[String, Bytes] = Map([])
  let mut file_sizes : Json = @json.null
  if ready {
    let output = csv_bytes({ columns, rows, })
    let derived = merge(descriptor("consolidated.csv", output), {
      "columns": Json(columns),
      "data_records": rows.length(),
    })
    let provenance : Json = {
      "contract_id": "moonfind.csv-consolidate-provenance.v1",
      "source": source,
      "plan": raw,
      "derived": derived,
      "groups": Json(groups),
      "policies": policies("consolidate"),
    }
    let derived_files = {
      "consolidated.csv": output,
      "provenance.json": pretty(provenance),
    }
    file_sizes = sizes(derived_files)
    for name, bytes in derived_files {
      if bytes.length() > 32768 {
        blockers.push(name + " exceeds 32 KiB; use a smaller input")
      }
    }
    if blockers.is_empty() {
      ignore(parse_csv(output))
      files["source.csv"] = data.bytes
      finish_bundle(
        "consolidate", files, "consolidated.csv", output, provenance,
      )
    }
  }
  let preview : Json = {
    "contract_id": "moonfind.csv-consolidate-preview.v1",
    "source": source,
    "plan": raw,
    "columns": Json(columns),
    "rows": Json(rows),
    "groups": Json(groups),
    "input_count": table.rows.length(),
    "group_count": groups.length(),
    "duplicate_group_count": duplicates,
    "conflict_group_count": conflict_count,
    "empty_key_records": Json(empty_keys),
    "output_count": if ready {
      Json(rows.length())
    } else {
      @json.null
    },
    "omitted_count": if ready {
      Json(table.rows.length() - rows.length())
    } else {
      @json.null
    },
    "can_convert": blockers.is_empty(),
    "blockers": Json(blockers),
    "policies": policies("consolidate"),
    "limitations": limitations("consolidate"),
  }
  {
    files,
    preview: if ready {
      merge(preview, { "file_sizes": file_sizes })
    } else {
      preview
    },
  }
}
