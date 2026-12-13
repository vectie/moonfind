///|
fn load_evidence_fixture(name : String) -> String {
  web_call(test_module("fs"), "readFileSync", [
    web("../../fixtures/" + name),
    web("utf8"),
  ]).cast()
}

///|
fn projected_input(
  raw : String,
  fields : Array[String],
  root~ : String = "",
  lines~ : Bool = false,
) -> String {
  Json(
    fields.map(field => {
      json_evidence_parse_mode(brief_text_hex(raw), root, lines, field)
    }),
  ).stringify()
}

///|
fn projected_table(
  raw : String,
  root~ : String = "",
  lines~ : Bool = false,
) -> JsonEvidenceTable raise {
  guard parse_evidence(brief_text_hex(raw), root, lines, "")
    is { "table": table, .. } else {
    fail("Missing table")
  }
  @json.from_json(table)
}

///|
fn projected_lens(
  raw : String,
  key : String,
  lines~ : Bool = false,
) -> JsonEvidenceLens raise {
  guard parse_evidence(brief_text_hex(raw), "", lines, key)
    is { "lens": lens, .. } else {
    fail("Missing lens")
  }
  @json.from_json(lens)
}

///|
fn projected_pairs(
  raw : String,
  fields : Array[String],
  lines~ : Bool = false,
) -> JsonEvidencePairs raise {
  guard evidence_pairs(projected_input(raw, fields, lines~))
    is { "pairs": pairs, .. } else {
    fail("Missing pairs")
  }
  @json.from_json(pairs)
}

///|
fn projected_csv(
  raw : String,
  fields : Array[String],
  selection : String,
  root~ : String = "",
  lines~ : Bool = false,
) -> JsonEvidenceCsv raise {
  guard project_csv(projected_input(raw, fields, root~, lines~), selection)
    is { "csv": csv, .. } else {
    fail("Missing CSV")
  }
  @json.from_json(csv)
}

///|
test "coverage partitions every row by source type and selection survives NDJSON reimport" {
  let kinds = [
    "missing", "null", "empty-string", "string", "number", "boolean", "array", "object",
  ]
  let values = ["null", "\"\"", "\" \"", "0", "false", "[]", "{}"]
  let raw = "[{}," + values.map(v => "{\"\": " + v + "}").join(",") + "]"
  let table = projected_table(raw)
  let original = Json(table).stringify()
  let fields = json_evidence_coverage(table)
  assert_eq(fields.length(), 1)
  assert_eq(fields[0].field, "")
  assert_eq(fields[0].total, 8)
  for i, kind in kinds {
    let selected = json_evidence_coverage_selection(table, 0, kind)
    assert_eq(selected, [i + 1])
    guard project_ndjson(original, Json(selected).stringify())
      is { "text": String(recovered), .. } else {
      fail("Missing output")
    }
    let replay = projected_table(recovered, lines=true)
    assert_eq(replay.rows.length(), 1)
    assert_eq(
      replay.rows[0].raw,
      table.rows[i].raw.replace_all(old=": ", new=":"),
    )
  }
  assert_eq(original, Json(table).stringify())
  for raw in ["[]", "[{},{}]", "{}"] {
    assert_eq(json_evidence_coverage(projected_table(raw)), [])
  }
  for kind in ["", "blocked", "invalid"] {
    assert_rejected(json_evidence_coverage_json(original, 0, kind))
  }
  for column in [-2, 1, 99] {
    assert_rejected(json_evidence_coverage_json(original, column, "null"))
  }
  assert_rejected(
    json_evidence_coverage_json(
      Json({ ..table, columns: ["", ""], }).stringify(),
      0,
      "null",
    ),
  )
}

///|
test "nested pointers distinguish unavailable paths from literal values with exact token spans" {
  let raw =
    #|[{},{"a":null},{"a":{}},{"a":{"x":null}},{"a":{"x":""}},{"a":{"x":" "}},{"a":{"x":false}},{"a":{"x":[]}},{"a":{"x":{}}},{"a":{"x":1.20e+5}},{"a":{"x":"\u6708"}}]
  let lens = projected_lens(raw, "/a/x")
  assert_eq(lens.rows.map(row => row.kind), [
    "missing", "blocked", "missing", "null", "empty-string", "string", "boolean",
    "array", "object", "number", "string",
  ])
  assert_eq(json_evidence_lens_selection(lens, "missing"), [1, 3])
  assert_eq(lens.rows[9].raw, "1.20e+5")
  assert_eq(lens.rows[10].text, "月")
  assert_eq(lens.rows[10].raw, "\"\\u6708\"")
  assert_eq(projected_lens("[]", "/none").total, 0)
  assert_eq(projected_lens("[{},{}]", "/none").buckets[0].count, 2)
  let tricky =
    #|[{"":{"a/b":{"~":{"__proto__":{"月":"ok"}}}}},{"":[10]},{"":{"01":7}}]
  assert_eq(
    projected_lens(tricky, "//a~1b/~0/__proto__/月").rows[0].text,
    "ok",
  )
  assert_eq(projected_lens(tricky, "//01").rows.map(v => v.kind), [
    "missing", "blocked", "number",
  ])
  assert_eq(projected_lens(tricky, "//0").rows[1].text, "10")
  assert_eq(projected_lens(tricky, "//1").rows[1].kind, "missing")
  for pointer in ["bare", "/~", "/a~2b", "/" + "x".repeat(1024)] {
    assert_rejected(
      json_evidence_parse_mode(brief_text_hex(raw), "", false, pointer),
    )
  }
}

///|
test "keyed object evidence preserves integer member order, escaped keys and record-relative value pointers" {
  let raw =
    #|{"10":{"a":1},"2":{"a":2},"":{"a":3},"a/b~":{"a":4},"__proto__":{"a":5},"constructor":{"a":6},"月":{"a":7}}
  let table = projected_table(raw)
  assert_eq(table.format, "json-object")
  assert_eq(table.rows.map(r => r.pointer), [
    "/10", "/2", "/", "/a~1b~0", "/__proto__", "/constructor", "/月",
  ])
  assert_eq(projected_lens(raw, "/a").rows[3].value_pointer, "/a~1b~0/a")
  let csv = projected_csv(raw, ["/a"], "[4]")
  assert_true(csv.text.contains("/a~1b~0"))
  for
    invalid in [
      "{\"a\":1}",
      "[false]",
      "{\"a\":{},\"\\u0061\":{}}",
      "[{\"x\":{\"a\":1,\"a\":2}}]",
      "[".repeat(34) + "{}" + "]".repeat(34),
    ] {
    assert_rejected(
      json_evidence_parse_mode(brief_text_hex(invalid), "", false, "/a"),
    )
  }
  for hex in ["00", "ff", "1", "zz", "00".repeat(32769)] {
    assert_rejected(json_evidence_parse_mode(hex, "", false, "/a"))
  }
}

///|
test "NDJSON compacts only external whitespace, deduplicates selection and preserves exact source tokens" {
  let raw =
    #|[ { "i":9007199254740993, "n": 1.00, "t":"a  b\n\"x\\y", "a":[ false, null ] }, {"x":"PRIVATE"}, {"n":1e400,"z":-0}, {} ]
  let table = projected_table(raw)
  let before = Json(table).stringify()
  guard project_ndjson(before, "[4,3,1,1]")
    is { "text": String(text), "record_count": Number(3, ..), .. } else {
    fail("NDJSON projection failed")
  }
  assert_eq(
    text, "{\"i\":9007199254740993,\"n\":1.00,\"t\":\"a  b\\n\\\"x\\\\y\",\"a\":[false,null]}\n{\"n\":1e400,\"z\":-0}\n{}\n",
  )
  assert_eq(Json(table).stringify(), before)
  let replay = projected_table(
    "\u{feff}\r\n" + text.replace_all(old="\n", new="\r\n\r\n"),
    lines=true,
  )
  assert_eq(replay.rows.map(r => r.source_line), [2, 4, 6])
  assert_eq(replay.rows[0].cells[0].text, "9007199254740993")
  assert_false(text.contains("PRIVATE"))
  for selected in ["[]", "[0]", "[5]", "[1.5]", "[\"1\"]", "{}", "not JSON"] {
    assert_rejected(json_evidence_ndjson_text(before, selected))
  }
  let first = table.rows[0]
  for
    changed in [
      { ..first, record_number: 2, },
      { ..first, raw: "null", },
      { ..first, raw: "[", },
      { ..first, raw: "{\"value\":\"" + "月".repeat(11000) + "\"}", },
    ] {
    assert_rejected(
      json_evidence_ndjson_text(
        Json({ ..table, rows: [changed], }).stringify(),
        "[1]",
      ),
    )
  }
}

///|
test "cohorts apply three-way all and any logic over source rows with explicit gaps" {
  let raw = load_evidence_fixture("json-evidence-cohort.json")
  let input = projected_input(
    raw,
    ["/site", "/interview/outcome"],
    root="/observations",
  )
  let criteria = Json(["\"school\"", "\"unresolved\""]).stringify()
  for any in [false, true] {
    guard evidence_cohort(input, criteria, any) is { "cohort": result, .. } else {
      fail("Missing cohort")
    }
    let cohort : JsonEvidenceCohort = @json.from_json(result)
    assert_eq(cohort.total, 10)
    assert_eq(
      cohort.matched,
      if any {
        [1, 2, 3, 4, 5, 6, 7, 8]
      } else {
        [1, 8]
      },
    )
    assert_eq(cohort.excluded, if any { [9] } else { [2, 3, 6, 9] })
    assert_eq(cohort.unresolved, if any { [10] } else { [4, 5, 7, 10] })
    assert_eq(cohort.rows[3].results[1], "missing")
    assert_eq(cohort.rows[4].results[1], "blocked")
    assert_eq(
      json_evidence_cohort_selection(cohort, "unresolved"),
      cohort.unresolved,
    )
  }
  for
    invalid in [
      "[]",
      Json(["null"]).stringify(),
      Json(["{}", "1"]).stringify(),
      Json(["1", "[]"]).stringify(),
      Json(["true", "x".repeat(1025)]).stringify(),
    ] {
    assert_rejected(json_evidence_cohort_text(input, invalid, false))
  }
}

///|
test "scalar equality and observed pair grouping use exact number spelling and decoded Unicode strings" {
  let values = [
    "1", "1.0", "1e0", "-0", "0", "1e400", "9007199254740993", "9007199254740994",
    "false", "null", "\"1\"", "\"\"", "\" \"", "\"é\"", "\"é\"", "\"E\"", "\"e\"",
  ]
  let raw = "[" +
    values.map(v => "{\"id\":" + v + ",\"b\":true}").join(",") +
    "]"
  let projected = projected_input(raw, ["/id"])
  for i, value in values {
    guard evidence_cohort(projected, Json([value]).stringify(), false)
      is { "cohort": { "matched": matched, .. }, .. } else {
      fail("Missing result")
    }
    assert_eq(matched, Json([i + 1]))
  }
  let pairs = projected_pairs(raw, ["/id", "/b"])
  assert_eq(pairs.scalar_count, values.length())
  assert_eq(pairs.groups.length(), values.length())
  assert_eq(
    pairs.groups.map(g => g.records),
    projected_pairs(raw, ["/b", "/id"]).groups.map(g => g.records),
  )
  let escaped = projected_pairs(
    "[{\"a\":\"\\u0061\",\"b\":2},{\"a\":\"a\",\"b\":2}]",
    ["/a", "/b"],
  )
  assert_eq(escaped.groups[0].records, [1, 2])
  assert_true(
    escaped.groups[0].rows[0].values[0].raw !=
    escaped.groups[0].rows[1].values[0].raw,
  )
}

///|
test "pairs partition non-scalar paths by kind and retain exact physical source lines" {
  let source = "\r\n{\"a\":[],\"b\":1}\n\n{\"a\":[1],\"b\":1}\n{}\n{\"a\":null,\"b\":false}\n"
  let pairs = projected_pairs(source, ["/a", "/b"], lines=true)
  assert_eq([pairs.total, pairs.scalar_count, pairs.gap_count], [4, 1, 3])
  assert_eq(pairs.groups.map(g => g.records), [[1, 2], [3], [4]])
  assert_eq(pairs.groups[0].rows.map(r => r.source_line), [2, 4])
  assert_eq(pairs.groups[0].rows[1].values[0].raw, "[1]")
  assert_eq(json_evidence_pair_selection(pairs, 2), [3])
  assert_eq(projected_pairs("[]", ["/a", "/b"]).groups, [])
  for
    fields in [
      ["/a"],
      ["/a", "/a"],
      ["", "/a"],
      ["/a", "/b", "/c"],
      ["/~a", "/b"],
    ] {
    assert_rejected(json_evidence_pairs_text(projected_input("[{}]", fields)))
  }
}

///|
test "CSV reopens independently with exact scalar values, nested containers, source lines and reversible formula prefixes" {
  let raw = load_evidence_fixture("json-projected-fields.json")
  let csv = projected_csv(
    raw,
    ["/interview/outcome", "/metrics/count"],
    "[6,4,5,1,3,1]",
    root="/observations",
  )
  let read = parse_test_csv(json_records_source(csv.text))
  assert_eq([csv.record_count, csv.field_count, csv.escaped_cells], [5, 2, 2])
  assert_eq(read.rows.map(row => row.values[0]), ["1", "3", "4", "5", "6"])
  assert_eq(read.rows.map(row => row.values[4]), [
    "string", "string", "blocked", "missing", "empty-string",
  ])
  assert_eq(read.rows.map(row => row.values[6]), [
    "9007199254740993", "'-0", "null", "", "0012",
  ])
  assert_eq(read.rows[0].values[3], "slow, needs \"review\"")
  assert_eq(read.rows[1].values[5], "apostrophe-prefix")
  assert_false(csv.text.contains("private_note"))
  let values = [
    "=1+1", " +1", "-2", " @call", "'already", "\tvalue", "\u{0}not-empty", "\u{7f}control",
    "plain\r\n\"quote\"",
  ]
  let lines = "\u{feff}\n" +
    values.map(v => Json::object({ "v": v }).stringify()).join("\n\n")
  let csv = projected_csv(
    lines,
    ["/v"],
    Json([ for i in 1..<(values.length() + 1) => i ]).stringify(),
    lines=true,
  )
  let read = parse_test_csv(json_records_source(csv.text))
  for i, row in read.rows {
    assert_eq(row.values[1], ((i + 1) * 2).to_string())
    assert_eq(row.values[2], "")
    assert_eq(row.values[3], (if i < 8 { "'" } else { "" }) + values[i])
  }
  let containers = projected_csv(
    "[{\"a/b\":[ 1e400, 1 ],\"~\":{\"x\":-0}}]",
    ["/a~1b", "/~0"],
    "[1]",
  )
  assert_true(containers.text.contains("[ 1e400, 1 ]"))
  assert_true(containers.text.contains("\"\"x\"\":-0"))
}

///|
test "projections reject stale row identities, mixed sources, bad pointers and unsupported selection shapes" {
  let one = json_evidence_parse_mode(
    brief_text_hex("[{\"a\":1}]"),
    "",
    false,
    "/a",
  )
  let two = json_evidence_parse_mode(
    brief_text_hex("[{\"a\":2}]"),
    "",
    false,
    "/b",
  )
  let other = json_evidence_parse_mode(
    brief_text_hex("[{\"a\":1}]"),
    "",
    false,
    "/b",
  )
  for
    changed in [
      two,
      other.replace_all(
        old="\"record_pointer\":\"/0\"",
        new="\"record_pointer\":\"/1\"",
      ),
    ] {
    let mixed = Json([one, changed]).stringify()
    assert_rejected(json_evidence_pairs_text(mixed))
    assert_rejected(
      json_evidence_cohort_text(
        mixed,
        Json(["true", "false"]).stringify(),
        false,
      ),
    )
    assert_rejected(json_evidence_csv_text(mixed, "[1]"))
  }
  for
    invalid in [
      "[]",
      "null",
      "[1]",
      "[\"\"]",
      "[\"a\"]",
      "[\"/~2\"]",
      "[\"/x\",\"/x\"]",
      Json([ for i in 0..<9 => "/" + i.to_string() ]).stringify(),
    ] {
    assert_rejected(json_evidence_csv_fields_text(invalid))
  }
  for invalid in ["[]", "[0]", "[2]", "[null]", "[false]"] {
    assert_rejected(json_evidence_csv_text(Json([one]).stringify(), invalid))
  }
}

///|
test "512 distinct pairs and eight projected fields use bounded source order without a cross product" {
  let raw = Json([ for i in 0..<512 => Json::object({ "a": i, "b": 512 - i }) ]).stringify()
  let pairs = projected_pairs(raw, ["/a", "/b"])
  assert_eq(pairs.groups.length(), 512)
  assert_eq(pairs.groups[511].records, [512])
  let csv = projected_csv(
    raw,
    ["/a", "/b", "/c", "/d", "/e", "/f", "/g", "/h"],
    Json([ for i in 1..<513 => i ]).stringify(),
  )
  assert_eq([csv.record_count, csv.field_count], [512, 8])
  let fields = Json::object(
    Map::from_iter([ for i in 0..<32 => (i.to_string(), Json(i)) ].iter()),
  )
  let full = Json([fields, ..Array::make(511, Json::empty_object())]).stringify()
  let table = projected_table(full)
  for field in json_evidence_coverage(table) {
    assert_eq(field.total, 512)
    assert_eq(field.buckets[0].count, 511)
  }
  assert_rejected(
    json_evidence_parse_mode(
      brief_text_hex(Json(Array::make(513, fields)).stringify()),
      "",
      false,
      "",
    ),
  )
}
