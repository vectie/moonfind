///|
test "recode distinguishes blank, unmatched, whitespace, case and numeric-looking labels without mutating original columns" {
  let raw = plan("category-recode")
  let input = fixture("category-recode.csv")
  let parsed = parse_csv(recode(input, raw).files["recoded.csv"])
  assert_eq(parsed.rows.map(row => row.values[3]), [
    "agree", "agree", "disagree", "unknown", "unanswered", " yes",
  ])
  let empty = parse_csv(
    recode(input, merge(raw, { "unmatched": "empty" })).files["recoded.csv"],
  )
  assert_eq(empty.rows[5].values, ["006", " yes", "sixth", ""])
  let values = csv_input("response\n0\nfalse\n\"a\r\nb\"\nY\ny\n")
  let literal = parse_csv(recode(values, raw).files["recoded.csv"])
  assert_eq(literal.rows.map(row => row.values[1]), [
    "0", "false", "a\r\nb", "agree", "y",
  ])
  for
    bad in (
      [
        { "unmatched": "error" },
        { "unmatched": "auto" },
        { "output_column": " response " },
        { "column": "Response" },
        { "mappings": [] },
        { "mappings": [{ "from": "Y", "to": "a" }, { "from": "Y", "to": "b" }] },
        { "mappings": [{ "from": null, "to": "a" }] },
      ] : Array[Json]) {
    rejected(() => recode(input, merge(raw, bad)))
  }
  rejected(() => {
    recode(
      csv_input("response\n" + "Y\n".repeat(100)),
      merge(raw, { "mappings": [{ "from": "Y", "to": "月".repeat(200) }] }),
    )
  })
}

///|
test "digest-bound corrections are simultaneous and preserve all untouched cells, coordinates and plan order" {
  let raw = plan("cell-corrections")
  let input = fixture("cell-corrections.csv")
  let bundle = correct(input, raw)
  let table = parse_csv(bundle.files["corrected.csv"])
  let original = parse_csv(input.bytes)
  let changes = entries(object(bundle.preview)["changes"], 3, 3)
  let order : Array[Int32] = []
  for item in changes {
    order.push(@json.from_json(object(item)["plan_correction_number"]))
  }
  assert_eq(order, [2, 3, 1])
  let edits = entries(object(raw)["corrections"], 3, 3)
  for edit in edits {
    let item = object(edit)
    let n : Int32 = @json.from_json(item["record_number"])
    let col = table.index(string_value(item["column"]))
    assert_eq(Json(original.rows[n - 2].values[col]), item["expected_old"])
    original.rows[n - 2].values[col] = string_value(item["replacement"])
  }
  assert_true(original == table)
  rejected(() => correct(csv_input(@utf8.decode(input.bytes) + "\n"), raw))
  let first = edits[0]
  for
    bad in (
      [
        { "column": "unknown" },
        { "expected_old": "other" },
        { "replacement": "" },
        { "record_number": 1 },
        { "record_number": 99 },
        { "record_number": 2.5 },
        { "replacement": false },
      ] : Array[Json]) {
    rejected(() => {
      correct(input, merge(raw, { "corrections": [merge(first, bad)] }))
    })
  }
  rejected(() => correct(input, merge(raw, { "corrections": [first, first] })))
  let data = csv_input("\u{feff}a,b\r\n001,\"u\nv\"")
  let patch = merge(raw, {
    "source_digest": digest(data.bytes),
    "corrections": [
      {
        "record_number": 2,
        "column": "b",
        "expected_old": "u\nv",
        "replacement": "=月",
      },
      {
        "record_number": 2,
        "column": "a",
        "expected_old": "001",
        "replacement": "002",
      },
    ],
  })
  let updated = correct(data, patch)
  assert_eq(updated.files["source.csv"], data.bytes)
  assert_eq(parse_csv(updated.files["corrected.csv"]).rows[0].values, [
    "002", "=月",
  ])
}

///|
test "consolidation groups exact tuples, retains conflicts and prior lineage, and keeps empty keys isolated" {
  let input = fixture("record-consolidation.csv")
  let raw = plan("record-consolidation")
  let bundle = consolidate(input, raw)
  assert_eq(
    bundle.files["consolidated.csv"],
    fixture("record-consolidation-expected.csv").bytes,
  )
  let info = object(bundle.preview)
  assert_eq(info["duplicate_group_count"], Json(2))
  assert_eq(info["conflict_group_count"], Json(2))
  let first = consolidate(
    input,
    merge(raw, { "duplicate_policy": "keep-first" }),
  )
  assert_eq(parse_csv(first.files["consolidated.csv"]).rows[0].values[6], "2")
  let blocked = consolidate(input, merge(raw, { "duplicate_policy": "error" }))
  assert_true(blocked.files.is_empty())
  assert_eq(object(blocked.preview)["output_count"], @json.null)
  assert_eq(object(blocked.preview)["rows"], Json::array([]))
  let data = csv_input(
    "participant,visit\n,1\n,1\na|b,c\na,b|c\n01,d\n1,d\na,d\nA,d\n a,d\né,d\ne\u{301},d",
  )
  assert_true(consolidate(data, raw).files.is_empty())
  let separate = consolidate(
    data,
    merge(raw, { "empty_keys": "keep-separate" }),
  )
  assert_eq(object(separate.preview)["output_count"], Json(11))
  assert_eq(object(separate.preview)["empty_key_records"], Json([2, 3]))
  for
    bad in (
      [
        { "key_columns": [] },
        { "key_columns": ["participant", "participant"] },
        { "duplicate_policy": "merge" },
        { "empty_keys": "join" },
      ] : Array[Json]) {
    rejected(() => consolidate(input, merge(raw, bad)))
  }
  rejected(() => {
    consolidate(
      csv_input("participant,visit, consolidation_source_record"),
      raw,
    )
  })
  let large = consolidate(
    csv_input(
      "participant,visit\n" +
      [ for i in 0..<512 => i.to_string() + ",x" ].join("\n"),
    ),
    raw,
  )
  assert_true(large.files.is_empty())
  assert_eq(object(large.preview)["can_convert"], Json(false))
}

///|
test "new directory output is exclusive and closed input FIFOs refuse before writes" {
  let fs = builtin("fs")
  let tmp = call(builtin("os"), "tmpdir", []).to_string()
  let root = io_call(fs, "mkdtempSync", [js(tmp + "/moonfind-files-")]).to_string()
  defer ignore(
    call(fs, "rmSync", [
      js(root),
      try! @js.Value::from_json({ "recursive": true }),
    ]),
  )
  let target = root + "/existing"
  let label = b"keep me"
  ignore(io_call(fs, "writeFileSync", [js(target), js(label)]))
  let options = [
    "bibliography",
    "convert",
    "--csv",
    fixture_path("csv-bibliography.csv"),
    "--plan",
    fixture_path("csv-bibliography-plan.json"),
    "--out-dir",
  ]
  let platform : String = (@js.globalThis.get_with_string("process") : @js.Value).get_with_string(
    "platform",
  )
  if platform != "win32" {
    let link = root + "/symlink"
    ignore(io_call(fs, "symlinkSync", [js(target), js(link)]))
    rejected(() => run_converter([..options, link]))
    let pipe = root + "/fifo"
    ignore(
      io_call(builtin("child_process"), "execFileSync", [
        js("mkfifo"),
        js(FixedArray::make(1, pipe)),
      ]),
    )
    rejected(() => read_bounded(pipe, 32768))
    rejected(() => read_bounded(pipe, 16384))
  }
  for existing in [target, root] {
    rejected(() => run_converter([..options, existing]))
  }
  assert_eq(read_bounded(target, 100), label)
  let out = root + "/new"
  let receipt = object(@json.parse(run_converter([..options, out])))
  assert_eq(receipt["selected_count"], Json(2))
  assert_eq(
    read_bounded(out + "/source.csv", 32768),
    fixture("csv-bibliography.csv").bytes,
  )
  rejected(() => run_converter([..options, out]))
}
