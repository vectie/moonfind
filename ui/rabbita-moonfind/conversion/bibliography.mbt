///|
fn bibliography(data : Input, raw : Json) -> Bundle raise {
  let (table, plan) = source_csv("bibliography", data, raw, [
    "mapping", "record_numbers",
  ])
  let fields = [
    "sourceID", "title", "type", "literalAuthor", "issuedText", "venue", "DOI", "URL",
    "abstract",
  ]
  let paths = [
    "id", "title", "type", "author[0].literal", "issued.literal", "container-title",
    "DOI", "URL", "abstract",
  ]
  let types = [
    "article", "article-journal", "book", "chapter", "dataset", "manuscript", "paper-conference",
    "report", "thesis", "webpage",
  ]
  let mapped = exact(plan["mapping"], fields)
  let mapping : Array[Json] = []
  let positions : Array[Int32] = []
  for i, field in fields {
    let name = mapped[field]
    let index = if name == @json.null && i >= 3 {
      -1
    } else {
      table.index(string_value(name))
    }
    guard index < 0 || !positions.contains(index) else {
      fail("Ambiguous reuse of a mapped column")
    }
    positions.push(index)
    mapping.push({
      "field": field,
      "csl_path": paths[i],
      "column_number": if index < 0 {
        @json.null
      } else {
        Json(index + 1)
      },
      "column_name": name,
    })
  }
  let selected = select_records(table, plan["record_numbers"])
  let references : Array[Json] = []
  let records : Array[Json] = []
  let previews : Array[Json] = []
  let ids : Set[String] = Set([])
  let omitted : Array[Int32] = []
  for row in table.rows {
    let id = row.values[positions[0]]
    let identity = normalized(id)
    guard !id.is_empty() && trimmed(id) == id && !ids.contains(identity) else {
      fail(
        "Record \{row.record_number}: blank, duplicate or ambiguous sourceID",
      )
    }
    ids.insert(identity)
    if !selected.contains(row.record_number) {
      omitted.push(row.record_number)
      continue
    }
    let title = row.values[positions[1]]
    let kind = row.values[positions[2]]
    guard !trimmed(title).is_empty() else {
      fail("Record \{row.record_number}: title is blank")
    }
    guard types.contains(kind) else {
      fail(
        "Record \{row.record_number}: supply a supported CSL type: " +
        types.join(", "),
      )
    }
    let item : Map[String, Json] = {
      "id": Json(id),
      "type": Json(kind),
      "title": Json(title),
    }
    let omissions : Array[Json] = []
    for i in 3..<fields.length() {
      let pos = positions[i]
      if pos < 0 || trimmed(row.values[pos]).is_empty() {
        let why = if pos < 0 { "unmapped" } else { "blank-cell" }
        omissions.push({ "field": fields[i], "reason": why })
        continue
      }
      let cell = row.values[pos]
      match fields[i] {
        "literalAuthor" => item["author"] = [{ "literal": cell }]
        "issuedText" => item["issued"] = { "literal": cell }
        _ => item[paths[i]] = Json(cell)
      }
    }
    let available = if item.contains("abstract") {
      "metadata-and-abstract"
    } else {
      "metadata-only"
    }
    references.push(Json(item))
    let record : Json = {
      "csl_record_number": references.length(),
      "source_record_number": row.record_number,
      "source_id": id,
      "availability": available,
      "omitted_fields": Json(omissions),
    }
    records.push(record)
    previews.push(merge(record, { "reference": Json(item) }))
  }
  let output = pretty(Json(references))
  let source = merge(
    merge(
      {
        "original_name": data.name,
        "retained_file": "source.csv",
        "bytes": data.bytes.length(),
        "digest": digest(data.bytes),
      },
      plan["source"],
    ),
    { "data_record_count": table.rows.length(), "columns": Json(table.columns) },
  )
  let unused : Array[Json] = [
    for i, name in table.columns if !positions.contains(i) => {
      { "column_number": i + 1, "column_name": name }
    }
  ]
  let common : Json = {
    "omitted_source_record_numbers": Json(omitted),
    "unmapped_columns": Json(unused),
    "policies": policies("bibliography"),
  }
  let provenance = merge(
    {
      "contract_id": "moonfind.csv-bibliography-provenance.v1",
      "source": source,
      "derived": descriptor("references.csl.json", output),
      "mapping": Json(mapping),
      "requested_record_numbers": Json(selected),
      "records": Json(records),
    },
    common,
  )
  let files = { "source.csv": data.bytes }
  finish_bundle(
    "bibliography", files, "references.csl.json", output, provenance,
  )
  let preview = merge(
    merge(
      {
        "contract_id": "moonfind.csv-bibliography-preview.v1",
        "source": source,
        "mapping": Json(mapping),
        "selected_count": references.length(),
        "references": Json(previews),
      },
      common,
    ),
    { "file_sizes": sizes(files), "limitations": limitations("bibliography") },
  )
  { files, preview, }
}
