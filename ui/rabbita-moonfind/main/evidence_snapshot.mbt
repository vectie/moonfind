///|
priv struct Snapshot {
  rows : Map[String, (Int32, Json)]
  projection : Projection
  pointers : Array[String]
}

///|
fn evidence_snapshot(input : String, label : String) -> Snapshot raise {
  let projection = evidence_project(
    input,
    2,
    9,
    "Choose a key and one to eight comparison fields.",
    "Enter a nonempty record key pointer and comparison field pointers.",
    label + ": all fields must inspect the same current source.",
  )
  let pointers = projection.lenses.map(l => l.pointer)
  guard evidence_unique(pointers[1:].to_owned()) else {
    fail("Choose each comparison field once.")
  }
  let rows : Map[String, (Int32, Json)] = Map([])
  let lines = projection.table.format == "jsonl"
  for i, row in projection.table.rows {
    let key = projection.lenses[0].rows[i]
    guard key.kind is ("string" | "boolean" | "number") else {
      fail(
        label +
        " record " +
        row.record_number.to_string() +
        ": key is " +
        key.kind +
        ". Choose a present nonempty string, number or boolean key in every record.",
      )
    }
    let identity = key.kind +
      ":" +
      (if key.kind == "string" { key.text } else { key.raw })
    if rows.get(identity) is Some((prior, _)) {
      fail(
        label +
        " records " +
        (prior + 1).to_string() +
        " and " +
        row.record_number.to_string() +
        ": duplicate " +
        key.kind +
        " key " +
        (if key.kind == "string" {
          Json(key.text).stringify()
        } else {
          key.raw
        }) +
        ". Choose a unique key; no records were paired.",
      )
    }
    let fields : Array[Json] = []
    for lens in projection.lenses[1:] {
      let value = lens.rows[i]
      fields.push({
        "pointer": lens.pointer,
        "source_value_pointer": if lines {
          @json.null
        } else {
          Json(value.value_pointer)
        },
        "kind": value.kind,
        "text": value.text,
        "raw": value.raw,
      })
    }
    let data : Json = {
      "source_record": row.record_number,
      "source_line": if lines {
        Json(row.source_line)
      } else {
        @json.null
      },
      "source_pointer": if lines {
        @json.null
      } else {
        Json(row.pointer)
      },
      "key": { "kind": key.kind, "text": key.text, "raw": key.raw },
      "fields": Json(fields),
    }
    rows[identity] = (i, data)
  }
  { rows, projection, pointers, }
}

///|
#derive(FromJson)
priv struct SnapshotSource {
  slot : Int32
  name : String
  origin : String
  captured_at : String
  kind : String
  array_pointer : String
}

///|
fn snapshot_metadata(meta : SnapshotSource, snapshot : Snapshot) -> Json raise {
  guard meta.slot >= 1 && meta.slot <= 8 else {
    fail("Current source descriptors are required.")
  }
  let format = snapshot.projection.table.format
  {
    "slot": meta.slot,
    "name": meta.name,
    "origin": meta.origin,
    "captured_at": meta.captured_at,
    "kind": meta.kind,
    "format": format,
    "array_pointer": if format == "jsonl" {
      @json.null
    } else {
      Json(meta.array_pointer)
    },
    "record_count": snapshot.rows.length(),
  }
}

///|
fn compare_snapshots(
  before : Snapshot,
  after : Snapshot,
  metadata : String,
) -> Json raise {
  guard before.pointers == after.pointers else {
    fail(
      "Both sources must use the same record key and ordered field pointers.",
    )
  }
  guard @json.parse(metadata)
    is { "before": left, "after": right, "brief_id": brief, .. } else {
    fail("Current source descriptors are required.")
  }
  let a : SnapshotSource = @json.from_json(left)
  let b : SnapshotSource = @json.from_json(right)
  guard a.slot != b.slot else {
    fail("Choose two different loaded source slots.")
  }
  let sources : Json = {
    "before": snapshot_metadata(a, before),
    "after": snapshot_metadata(b, after),
  }
  let records : Array[Json] = []
  let counts : Map[String, Int32] = {
    "added": 0,
    "removed": 0,
    "changed": 0,
    "unchanged_fields": 0,
  }
  for key, entry in before.rows {
    let (i, data) = entry
    let fields : Array[String] = []
    let (status, partner) = match after.rows.get(key) {
      None => ("removed", @json.null)
      Some((j, other)) => {
        for k in 1..<before.pointers.length() {
          let x = before.projection.lenses[k].rows[i]
          let y = after.projection.lenses[k].rows[j]
          if x.kind != y.kind || x.raw != y.raw {
            fields.push(before.pointers[k])
          }
        }
        (if fields.is_empty() { "unchanged_fields" } else { "changed" }, other)
      }
    }
    counts[status] = counts[status] + 1
    records.push({
      "status": status,
      "changed_fields": Json(fields),
      "before": data,
      "after": partner,
    })
  }
  for key, entry in after.rows {
    if !before.rows.contains(key) {
      counts["added"] = counts["added"] + 1
      records.push({
        "status": "added",
        "changed_fields": [],
        "before": null,
        "after": entry.1,
      })
    }
  }
  let report : Json = {
    "contract_id": "moonfind.json-snapshot-comparison.v1",
    "brief_id": brief,
    "key_pointer": before.pointers[0],
    "field_pointers": Json(before.pointers[1:].to_owned()),
    "key_matching": "Typed keys: decoded exact strings; original number tokens; boolean tokens. No coercion, case folding or Unicode normalization.",
    "field_comparison": "Selected field kind and exact source token. Whitespace, member order or escape changes inside a selected token count. Unselected fields are not compared.",
    "sources": sources,
    "counts": Json(counts),
    "records": Json(records),
    "boundary": "Reading artifact only. Source descriptors are supplied capture metadata, not authenticated provenance or a newly verified digest. No source body, host manifest or saved brief revision is included. Chosen containers include all descendants. No truth, freshness or source-rights approval is implied.",
  }
  let text = report.stringify(indent=2) + "\n"
  guard @utf8.encode(text).length() <= 1048576 else {
    fail(
      "Comparison exceeds 1 MiB. Choose fewer fields or smaller captures. Nothing was truncated.",
    )
  }
  {
    "comparison": {
      "text": text,
      "added": counts["added"],
      "removed": counts["removed"],
      "changed": counts["changed"],
      "unchanged_fields": counts["unchanged_fields"],
    },
  }
}
