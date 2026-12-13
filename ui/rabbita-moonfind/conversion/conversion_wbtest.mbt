///|
fn fixture_path(name : String) -> String {
  call(@js.globalThis.get_with_string("process"), "cwd", []).to_string() +
  "/../../fixtures/" +
  name
}

///|
fn fixture(name : String) -> Input raise {
  { name, bytes: read_bounded(fixture_path(name), 32768), }
}

///|
fn plan(name : String) -> Json raise {
  parse_plan(fixture(name + "-plan.json").bytes)
}

///|
fn csv_input(text : String) -> Input {
  { name: "sample.csv", bytes: @utf8.encode(text), }
}

///|
fn[T] rejected(run : () -> T raise) -> Unit raise {
  let failed = try {
    ignore(run())
    false
  } catch {
    _ => true
  }
  assert_true(failed)
}

///|
fn json_bytes(bytes : Bytes) -> Json raise {
  @json.parse(@utf8.decode(bytes))
}

///|
fn verify_bundle(bundle : Bundle) -> Unit raise {
  let manifest = object(json_bytes(bundle.files["manifest.json"]))
  let files = entries(manifest["files"], 3, 10)
  assert_eq(files.length() + 1, bundle.files.length())
  assert_eq(bundle.files.keys().to_array().last(), Some("manifest.json"))
  for file in files {
    let item = exact(file, ["name", "bytes", "digest"])
    let data = bundle.files[string_value(item["name"])]
    assert_eq(Json(data.length()), item["bytes"])
    assert_eq(Json(digest(data)), item["digest"])
    assert_true(data.length() <= 32768)
  }
  assert_eq(
    pretty(json_bytes(bundle.files["provenance.json"])),
    bundle.files["provenance.json"],
  )
}

///|
test "CSV preserves BOM, quotes, multiline fields and lexical values and rejects invalid structure and ambiguous names" {
  let table = parse_csv(
    csv_input("\u{feff}a,b,c\r\n\"月,\r\n\"\"🌒\"\"\",001,=1+1\r,0,").bytes,
  )
  assert_eq(table.rows[0].values, ["月,\r\n\"🌒\"", "001", "=1+1"])
  assert_eq(table.rows[1].values, ["", "0", ""])
  assert_true(parse_csv(checked_csv(table)) == table)
  for
    text in [
      "",
      "\u{feff}",
      "a, ",
      "a, a",
      "é,e\u{301}",
      "a,b\nx",
      "a\n\"x",
      "a\n\"x\"b",
      "a\nab\"",
      "a\n" + "1\n".repeat(513),
      "a\n" + "x".repeat(32767),
      [ for i in 0..<33 => i.to_string() ].join(","),
    ] {
    rejected(() => parse_csv(@utf8.encode(text)))
  }
  rejected(() => parse_csv(b"\xff"))
  assert_eq(
    parse_csv(@utf8.encode("id\n" + "v\n".repeat(512))).rows.length(),
    512,
  )
  assert_eq(
    parse_csv(@utf8.encode("id\n" + "x".repeat(32765))).rows.length(),
    1,
  )
}

///|
test "generated corpus reopens quoted CSV with every source cell intact" {
  let values = [
    "", "0", "-0", "10e10", "a\"b", "a\nb", "a\rb", "a\r\nb", "a,b", "🌒", "\u{0}",
    "=A1", "'x", "  ",
  ]
  let rows : Array[Row] = []
  for a in values {
    for b in values {
      rows.push({ record_number: rows.length() + 2, values: [a, b, a + b], })
    }
  }
  let table : Table = { columns: ["a", "b", "both"], rows, }
  assert_true(parse_csv(checked_csv(table)) == table)
}

///|
test "plans reject duplicate decoded keys, invalid bytes, oversized documents, and malformed flags" {
  for
    input in [
      b"{\"a\":1,\"\\u0061\":2}",
      b"{\"x\":{\"a\":1,\"a\":null}}",
      b"\xff",
      b"{",
      @utf8.encode(" ".repeat(16384) + "{}"),
    ] {
    rejected(() => parse_plan(input))
  }
  for
    args in [
      [],
      ["unknown", "inspect"],
      ["append", "convert", "--plan", "p"],
      ["pivot", "preview", "--csv", "a.csv"],
      ["correct", "inspect", "--csv", "a.csv", "--csv", "b.csv"],
      ["recode", "convert", "--csv", "--plan"],
      ["children", "preview", "--json", "a.csv", "--plan", "x"],
      ["append", "inspect", "--csv", ""],
      ["unpivot", "inspect", "--extra", "yes"],
    ] {
    rejected(() => run_converter(args))
  }
  rejected(() => read_bounded(fixture_path(""), 32768))
  rejected(() => read_bounded(fixture_path("survey-wide.csv"), 2))
  assert_true(run_converter(["--help"]).contains("inspect"))
}

///|
test "every bundle retains all originals and verified file digests and rejects unauthorized plans" {
  let cases = [
    ("append", "append", "append-east.csv"),
    ("bibliography", "csv-bibliography", "csv-bibliography.csv"),
    ("consolidate", "record-consolidation", "record-consolidation.csv"),
    ("correct", "cell-corrections", "cell-corrections.csv"),
    ("pivot", "pivot", "pivot-responses.csv"),
    ("recode", "category-recode", "category-recode.csv"),
    ("unpivot", "survey-unpivot", "survey-wide.csv"),
    ("children", "child-observations", "child-observations.json"),
    ("children", "child-map-observations", "child-map-observations.json"),
  ]
  for item in cases {
    let (tool, name, file) = item
    let inputs = [fixture(file)]
    if tool == "append" {
      inputs.push(fixture("append-west.csv"))
    }
    let raw = plan(name)
    let bundle = convert(tool, inputs, raw)
    verify_bundle(bundle)
    let original = match tool {
      "append" => "source-1.csv"
      "children" => "source.json"
      _ => "source.csv"
    }
    assert_eq(bundle.files[original], inputs[0].bytes)
    assert_eq(convert(tool, inputs, raw).files, bundle.files)
    for
      extra in (
        [
          { "extra": false },
          { "contract_id": "wrong" },
          { "source": {} },
          {
            "source": {
              "origin": "test",
              "captured_at": "now",
              "access": "denied",
              "restrictions": "local",
            },
          },
        ] : Array[Json]) {
      rejected(() => convert(tool, inputs, merge(raw, extra)))
    }
  }
}

///|
test "bibliography maps explicitly to the native CSL fixture and reports omissions without inferring absent metadata" {
  let input = fixture("csv-bibliography.csv")
  let raw = plan("csv-bibliography")
  let bundle = bibliography(input, raw)
  assert_eq(
    json_bytes(bundle.files["references.csl.json"]),
    json_bytes(fixture("csv-bibliography.expected.csl.json").bytes),
  )
  let info = object(json_bytes(bundle.files["provenance.json"]))
  assert_eq(info["omitted_source_record_numbers"], Json([4]))
  assert_eq(info["requested_record_numbers"], Json([3, 2]))
  assert_true(info["unmapped_columns"].stringify().contains("curator_note"))
  let cards = entries(info["records"], 2, 2)
  assert_eq(object(cards[0])["availability"], Json("metadata-and-abstract"))
  assert_eq(object(cards[1])["availability"], Json("metadata-only"))
  assert_true(cards[1].stringify().contains("blank-cell"))
  let skip = merge(raw, {
    "mapping": merge(object(raw)["mapping"], { "abstract": null }),
  })
  assert_true(
    bibliography(input, skip).preview.stringify().contains("unmapped"),
  )
  let rows = parse_csv(input.bytes)
  let mutated = rows.rows[2].values
  for id in ["", "001", " 003", "003 "] {
    mutated[0] = id
    rejected(() => bibliography({ ..input, bytes: csv_bytes(rows), }, raw))
  }
  mutated[0] = "003"
  for change in [("title", ""), ("item_type", "unknown")] {
    rows.rows[0].values[rows.index(change.0)] = change.1
    rejected(() => bibliography({ ..input, bytes: csv_bytes(rows), }, raw))
    rows.rows[0].values[1] = "Title"
  }
  for
    cols in (
      [
        { "title": "source_id" },
        { "title": null },
        { "type": "missing" },
        { "new": 1 },
      ] : Array[Json]) {
    rejected(() => {
      bibliography(
        input,
        merge(raw, { "mapping": merge(object(raw)["mapping"], cols) }),
      )
    })
  }
  for selection in [[], [1], [2, 2], [9]] {
    rejected(() => {
      bibliography(input, merge(raw, { "record_numbers": Json(selection) }))
    })
  }
}

///|
test "mapped append preserves duplicate records, blanks, private original columns and ordered source coordinates" {
  let inputs = [fixture("append-east.csv"), fixture("append-west.csv")]
  let raw = plan("append")
  let bundle = append_tables(inputs, raw)
  let parsed = parse_csv(bundle.files["appended.csv"])
  assert_eq(parsed.rows[1].values, ["east", "3", "0001", "line\nanswer"])
  assert_eq(bundle.files["source-2.csv"], inputs[1].bytes)
  assert_false(@utf8.decode(bundle.files["appended.csv"]).contains("secret"))
  let info = object(json_bytes(bundle.files["provenance.json"]))
  assert_eq(info["row_map"], Json([[2, 1, 2], [3, 1, 3], [4, 2, 2], [5, 2, 3]]))
  let specs = entries(object(raw)["sources"], 2, 2)
  for
    bad in (
      [
        { "id": "east" },
        { "access": "denied" },
        { "mapping": ["id", "id"] },
        { "mapping": ["missing", "response"] },
        { "origin": " " },
      ] : Array[Json]) {
    rejected(() => {
      append_tables(
        inputs,
        merge(raw, { "sources": [specs[0], merge(specs[1], bad)] }),
      )
    })
  }
  for names in [["source_id", "value"], ["id", " id"], ["id"]] {
    rejected(() => append_tables(inputs, merge(raw, { "columns": Json(names) })))
  }
  rejected(() => append_tables([inputs[0]], raw))
  rejected(() => {
    append_tables(
      [csv_input("person,answer\n" + "v,x\n".repeat(512)), inputs[1]],
      raw,
    )
  })
}

///|
test "pivot records first-appearance order and maps duplicate decisions without conflating an empty cell with absence" {
  let raw = plan("pivot")
  let input = fixture("pivot-responses.csv")
  let bundle = pivot(input, raw)
  let table = parse_csv(bundle.files["pivoted.csv"])
  assert_eq(table.columns, ["person", "quality", "comment"])
  assert_eq(table.rows[1].values, ["002", "5", ""])
  let first = pivot(input, merge(raw, { "duplicate_policy": "first" }))
  assert_eq(parse_csv(first.files["pivoted.csv"]).rows[1].values, [
    "002", "3", "",
  ])
  assert_true(first.preview.stringify().contains("\"source_records\":[3,5]"))
  for
    bad in (
      [
        { "duplicate_policy": "error" },
        { "duplicate_policy": "skip" },
        { "column_column": "person" },
      ] : Array[Json]) {
    rejected(() => pivot(input, merge(raw, bad)))
  }
  for
    text in [
      "",
      "a,person,3",
      "a, ,0",
      [ for i in 0..<32 => "a," + i.to_string() + ",1" ].join("\n"),
    ] {
    rejected(() => pivot(csv_input("person,question,response\n" + text), raw))
  }
}

///|
test "unpivot preserves logical coordinates and empty-answer policy, guarding expansion before omission" {
  let raw = plan("survey-unpivot")
  let input = fixture("survey-wide.csv")
  let bundle = unpivot(input, raw)
  let table = parse_csv(bundle.files["answers.csv"])
  assert_eq(
    Json([table.columns, ..table.rows.map(r => r.values)]),
    json_bytes(fixture("survey-unpivot.expected.json").bytes),
  )
  let omitted = unpivot(input, merge(raw, { "empty_policy": "omit-empty" }))
  assert_eq(object(omitted.preview)["omitted_empty_cells"], Json([[3, 3]]))
  let tiny = merge(raw, {
    "context_columns": [],
    "question_columns": ["a", "b"],
    "record_numbers": [2],
  })
  let chars = unpivot(
    csv_input("a,b\n ,\n"),
    merge(tiny, { "empty_policy": "omit-empty" }),
  )
  assert_eq(parse_csv(chars.files["answers.csv"]).rows[0].values, [
    "2", "1", "a", " ",
  ])
  let many = csv_input("a,b\n" + ",\n".repeat(257))
  let limit = merge(tiny, { "record_numbers": Json([ for i in 2..<258 => i ]) })
  assert_eq(
    parse_csv(unpivot(many, limit).files["answers.csv"]).rows.length(),
    512,
  )
  rejected(() => {
    unpivot(
      many,
      merge(limit, {
        "empty_policy": "omit-empty",
        "record_numbers": Json([ for i in 2..<259 => i ]),
      }),
    )
  })
  rejected(() => {
    unpivot(
      csv_input("a,b,z\n1,2," + "月".repeat(6000)),
      merge(tiny, { "context_columns": ["z"] }),
    )
  })
  for
    bad in (
      [
        { "empty_policy": "infer" },
        { "question_columns": [] },
        { "context_columns": ["handoff_notes"] },
        { "record_numbers": [2, 2] },
      ] : Array[Json]) {
    rejected(() => unpivot(input, merge(raw, bad)))
  }
}
