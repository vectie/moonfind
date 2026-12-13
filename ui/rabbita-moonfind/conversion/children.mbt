///|
priv struct Projection {
  scope : String
  pointer : String
  name : String
}

///|
fn projections(
  raw : Json,
  keyed : Bool,
  mode : String,
) -> (Array[Projection], Array[String]) raise {
  let columns = [
    "source_digest", "parent_index", "parent_pointer", "child_index", "child_pointer",
  ]
  let fields : Array[Projection] = []
  let value_scope = if keyed { "value" } else { "child" }
  for item in entries(raw, 1, 13) {
    let obj = exact(item, ["scope", "pointer", "name"])
    let scope = string_value(obj["scope"])
    let pointer = string_value(obj["pointer"])
    ignore(pointer_tokens(pointer))
    let name = text(obj["name"], 80)
    guard scope == "parent" || scope == value_scope || (keyed && scope == "key") else {
      fail("Unsupported field scope")
    }
    if scope == "key" || (scope == value_scope && mode == "scalars") {
      guard pointer.is_empty() else {
        fail("Use the empty pointer for keys and scalar values")
      }
    }
    columns.push(name)
    columns.push(name + "_kind")
    fields.push({ scope, pointer, name, })
  }
  guard fields.iter().any(f => f.scope == value_scope) &&
    (!keyed || fields.iter().any(f => f.scope == "key")) else {
    fail("Choose a value field and include a key for maps")
  }
  ignore(checked_csv({ columns, rows: [], }))
  (fields, columns)
}

///|
fn observation(
  doc : Document,
  fields : Array[Projection],
  parent : Node,
  parent_ptr : String,
  child : Member,
  child_ptr : String,
  values : Array[String],
) -> Array[Json] raise {
  let cells : Array[Json] = []
  for field in fields {
    if field.scope == "key" {
      values.push(doc.text[child.start:child.end].to_owned())
      values.push("string")
      cells.push({
        "column": field.name,
        "pointer": child_ptr,
        "target": "member_key",
        "kind": "string",
        "span_utf16": [child.start, child.end],
      })
      continue
    }
    let (base, pointer) = if field.scope == "parent" {
      (parent, parent_ptr)
    } else {
      (child.value, child_ptr)
    }
    let node = base.lookup(field.pointer)
    let kind = node.map(n => n.kind).unwrap_or("missing")
    let span : Json = match node {
      Some(n) => [n.start, n.end]
      None => @json.null
    }
    values.push(node.map(n => doc.text[n.start:n.end].to_owned()).unwrap_or(""))
    values.push(kind)
    cells.push({
      "column": field.name,
      "pointer": pointer + field.pointer,
      "kind": kind,
      "span_utf16": span,
    })
  }
  cells
}

///|
fn children(data : Input, raw : Json) -> Bundle raise {
  let doc = parse_document(data.bytes)
  ignore(text(Json(data.name), 512))
  guard basename(data.name) == data.name &&
    data.name.to_lower().has_suffix(".json") else {
    fail("Choose a local JSON basename")
  }
  let keyed = raw is { "contract_id": "moonfind.json-child-map-plan.v1", .. }
  let container = if keyed { "map" } else { "array" }
  let contract = if keyed {
    "moonfind.json-child-map-"
  } else {
    "moonfind.json-children-"
  }
  let empty = "empty_" + container + "s"
  let missing = "missing_" + container + "s"
  let plan = exact(raw, [
    "contract_id", "source_digest", "parent_pointer", "children_pointer", "child_mode",
    empty, missing, "fields", "source",
  ])
  guard plan["contract_id"] == Json(contract + "plan.v1") &&
    pretty(raw).length() <= 16384 else {
    fail("Use a supported child plan up to 16 KiB")
  }
  let hash = digest(data.bytes)
  guard Json(hash) == plan["source_digest"] else {
    fail(
      "Source digest changed. Inspect the current original and review a new plan.",
    )
  }
  let parent_ptr = string_value(plan["parent_pointer"])
  let relative = string_value(plan["children_pointer"])
  ignore(pointer_tokens(relative))
  guard !relative.is_empty() else { fail("Choose a nonempty children pointer") }
  let mode = string_value(plan["child_mode"])
  guard mode is ("records" | "scalars") else {
    fail("Child mode must be records or scalars")
  }
  for key in [empty, missing] {
    guard string_value(plan[key]) is ("error" | "skip") else {
      fail("Choose error or skip for " + key)
    }
  }
  source_check(
    exact(plan["source"], ["origin", "captured_at", "restrictions", "access"]),
  )
  let (fields, columns) = projections(plan["fields"], keyed, mode)
  guard doc.root.lookup(parent_ptr) is Some(root) &&
    root.kind == "array" &&
    root.children.length() <= 512 else {
    fail("Choose a parent array of at most 512 records")
  }
  let rows : Array[Row] = []
  let parents : Array[Json] = []
  let lineage : Array[Json] = []
  let blockers : Array[String] = []
  let mut skipped = 0
  let mut output_size = csv_bytes({ columns, rows, }).length()
  let mut lineage_size = 0
  for i, entry in root.children {
    let pointer = parent_ptr + "/" + i.to_string()
    let parent = entry.value
    guard parent.kind == "object" else {
      fail("Parent " + pointer + " must be an object")
    }
    let collection = parent.lookup(relative)
    let path = pointer + relative
    let state = match collection {
      None => "missing"
      Some(node) => {
        guard node.kind == (if keyed { "object" } else { "array" }) else {
          fail("Child " + container + " " + path + " is " + node.kind)
        }
        if node.children.is_empty() {
          "empty"
        } else {
          "children"
        }
      }
    }
    let action = match state {
      "missing" => string_value(plan[missing])
      "empty" => string_value(plan[empty])
      _ => "expand"
    }
    let count = collection
      .map(n => Json(n.children.length()))
      .unwrap_or(@json.null)
    parents.push({
      "parent_index": i,
      "parent_pointer": pointer,
      "children_pointer": path,
      "state": state,
      "child_count": count,
      "action": action,
    })
    if action == "error" {
      blockers.push(
        state +
        " child " +
        container +
        " at " +
        path +
        "; choose skip explicitly or repair a separate source copy",
      )
      continue
    }
    if action == "skip" {
      skipped += 1
      continue
    }
    for j, child in collection.unwrap().children {
      let child_ptr = path + "/" + escaped(child.key)
      if mode == "records" {
        guard child.value.kind == "object" else {
          fail("Child " + child_ptr + " must be an object in records mode")
        }
      } else {
        guard !(child.value.kind is ("object" | "array")) else {
          fail("Child " + child_ptr + " must be scalar in scalars mode")
        }
      }
      guard rows.length() < 512 else {
        fail("Expansion exceeds 512 observations")
      }
      let values = [hash, i.to_string(), pointer, j.to_string(), child_ptr]
      let cells = observation(
        doc, fields, parent, pointer, child, child_ptr, values,
      )
      output_size += csv_bytes({ columns: values, rows: [], }).length()
      guard output_size <= 32768 else {
        fail("observations.csv exceeds 32 KiB")
      }
      let number = rows.length() + 2
      let coordinates : Json = {
        "csv_record": number,
        "parent_index": i,
        "parent_pointer": pointer,
        "child_index": j,
        "child_pointer": child_ptr,
        "cells": Json(cells),
      }
      let record = if keyed {
        merge(coordinates, { "child_key": child.key })
      } else {
        coordinates
      }
      lineage_size += pretty(record).length()
      guard lineage_size <= 32768 else {
        fail("provenance.json exceeds 32 KiB")
      }
      rows.push({ record_number: number, values, })
      lineage.push(record)
    }
  }
  let source = merge(
    {
      "original_name": data.name,
      "retained_file": "source.json",
      "digest": hash,
      "bytes": data.bytes.length(),
    },
    plan["source"],
  )
  let policy = child_policies(keyed)
  let preview : Json = {
    "contract_id": contract + "preview.v1",
    "source": source,
    "plan": raw,
    "columns": Json(columns),
    "rows": Json(rows),
    "lineage": Json(lineage),
    "parents": Json(parents),
    "blockers": Json(blockers),
    "can_convert": blockers.is_empty(),
    "parent_count": parents.length(),
    "candidate_count": rows.length(),
    "output_count": if blockers.is_empty() {
      Json(rows.length())
    } else {
      @json.null
    },
    "skipped_parent_count": skipped,
    "policies": policy,
    "limitations": child_limits,
  }
  if !blockers.is_empty() {
    return { files: Map([]), preview, }
  }
  let output = checked_csv({ columns, rows, })
  let derived = merge(descriptor("observations.csv", output), {
    "columns": Json(columns),
    "data_records": rows.length(),
  })
  let info = pretty({
    "contract_id": contract + "provenance.v1",
    "source": source,
    "plan": raw,
    "derived": derived,
    "parents": Json(parents),
    "records": Json(lineage),
    "policies": policy,
  })
  guard info.length() <= 32768 else { fail("provenance.json exceeds 32 KiB") }
  let file_sizes = sizes({ "observations.csv": output, "provenance.json": info })
  let files = {
    "source.json": data.bytes,
    "observations.csv": output,
    "provenance.json": info,
  }
  let metadata : Array[Json] = [
    for name, bytes in files => {
      { "name": name, "bytes": bytes.length(), "digest": digest(bytes) }
    }
  ]
  files["manifest.json"] = pretty({
    "contract_id": contract + "bundle.v1",
    "files": Json(metadata),
    "limitations": child_limits,
  })
  { files, preview: merge(preview, { "file_sizes": file_sizes }), }
}
