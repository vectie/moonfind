///|
fn join_contract(
  left : CsvIntake,
  right : CsvIntake,
  lk~ : Int32 = 1,
  rk~ : Int32 = 1,
  mode~ : String = "inner",
  fields~ : Array[Int32]? = None,
) -> CsvJoinPreview raise {
  let earlier = Json([left, right]).stringify()
  let result = csv_join_preview({
    ..empty_csv_join(),
    left: Some(left),
    right: Some(right),
    left_key: lk,
    right_key: rk,
    mode,
    right_fields: fields.unwrap_or(
      [
        for i in 1..<(right.columns.length() + 1) => i
      ],
    ),
  })
  assert_eq(Json([left, right]).stringify(), earlier)
  if result.issue.is_empty() {
    let parsed = parse_test_csv({
      ..left.source,
      content_hex: brief_text_hex(result.text),
    })
    assert_eq(parsed.columns, result.columns)
    assert_eq(parsed.rows, result.rows)
  } else {
    assert_eq(result.text, "")
    assert_true(result.rows.is_empty())
  }
  result
}

///|
test "inner and left join preserve untrimmed string keys, quoted CRLF, empty and repeated source locators" {
  let columns = ["id", "note"]
  let left = csv_join_fixture("left.csv", columns, [
    ["001", "comma, \"quote\"\r\nline"],
    ["1", "=SUM(A1:A2)"],
    ["A", "capital"],
    ["a", "lower"],
    [" A", "space"],
    ["", "empty"],
    ["001", "repeated"],
    ["missing", "unknown"],
  ])
  let right = csv_join_fixture("right.csv", columns, [
    ["001", "long 9007199254740993"],
    ["1", ""],
    ["a", "月面"],
    [" A", "literal space"],
    ["", "never matches"],
    ["orphan", "not on left"],
  ])
  let inner = join_contract(left, right)
  assert_eq(
    [
      inner.matched,
      inner.unmatched_left,
      inner.unmatched_right,
      inner.empty_left,
      inner.empty_right,
      inner.duplicate_left,
      inner.duplicate_right,
    ],
    [5, 3, 2, 1, 1, 1, 0],
  )
  assert_eq(inner.rows[0].values, [
    "2", "2", "001", "comma, \"quote\"\r\nline", "001", "long 9007199254740993",
  ])
  assert_eq(inner.rows[1].values[3], "=SUM(A1:A2)")
  let all = join_contract(left, right, mode="left")
  assert_eq(all.rows.length(), 8)
  assert_eq(all.rows[1].values[1], "3")
  assert_eq(all.rows[2].values[1], "")
  assert_eq(all.rows[5].values[1], "")
  assert_eq(
    join_contract(
      left,
      csv_join_fixture("b.csv", ["value", "foreign"], [["yes", "001"]]),
      rk=2,
    ).matched,
    2,
  )
  let dup = join_contract(
    left,
    csv_join_fixture("b.csv", ["id"], [["001"], ["001"], ["orphan"], ["orphan"]]),
  )
  assert_eq(dup.duplicate_right, 2)
  assert_true(dup.issue.contains("duplicate"))
  let blanks = join_contract(
    left,
    csv_join_fixture("b.csv", ["id"], [[""], [""], ["001"]]),
  )
  assert_eq([blanks.duplicate_right, blanks.empty_right, blanks.matched], [
    0, 2, 2,
  ])
}

///|
test "join retains literal prototype-like keys, distinct Unicode forms and inert formulas" {
  let values = [
    "__proto__", "constructor", "toString", "=1+1", "é", "é", "0", "-0", "000",
    " ", "\n", "<script>literal</script>",
  ]
  let t = csv_join_fixture("data.csv", ["id"], values.map(value => [value]))
  assert_eq(join_contract(t, t).matched, values.length())
  let empty = csv_join_fixture("empty.csv", ["id"], [])
  assert_eq(join_contract(t, empty).rows, [])
  assert_eq(join_contract(empty, empty).columns.length(), 4)
}

///|
test "join rejects ambiguous headers, incomplete rows, stale identities and invalid column indexes" {
  let table = csv_join_fixture("data.csv", ["id"], [["a"]])
  for
    invalid in [
      csv_join_fixture("same.csv", ["id", "id"], [["a", "b"]]),
      csv_join_fixture("blank.csv", [" "], [["x"]]),
      { ..table, total_count: 99, },
      { ..table, rows: [{ record_number: 1, values: ["a"], }], },
      { ..table, rows: [{ record_number: 2, values: [], }], },
    ] {
    assert_rejected(
      csv_join_preview_text(
        Json(invalid).stringify(),
        Json(table).stringify(),
        1,
        1,
        "left",
        "[1]",
      ),
    )
  }
  for key in [-1, 0, 2] {
    assert_rejected(
      csv_join_preview_text(
        Json(table).stringify(),
        Json(table).stringify(),
        key,
        1,
        "inner",
        "[1]",
      ),
    )
  }
  for fields in ["[]", "[1,1]", "[0]", "[2]", "[1.2]"] {
    assert_rejected(
      csv_join_preview_text(
        Json(table).stringify(),
        Json(table).stringify(),
        1,
        1,
        "left",
        fields,
      ),
    )
  }
}

///|
test "join refuses oversized UTF-8 and wide expansion but accepts exact record and column boundaries" {
  let table = csv_join_fixture("left.csv", ["id"], Array::make(512, ["same"]))
  let right = csv_join_fixture("right.csv", ["id"], [["same"]])
  assert_eq(join_contract(table, right).rows.length(), 512)
  let wide = csv_join_fixture(
    "wide.csv",
    [
      for i in 0..<15 => "c" + i.to_string()
    ],
    [],
  )
  assert_eq(join_contract(wide, wide).columns.length(), 32)
  let wider = csv_join_fixture(
    "wider.csv",
    [
      for i in 0..<16 => "c" + i.to_string()
    ],
    [],
  )
  assert_true(join_contract(wide, wider).issue.contains("32 columns"))
  let repeated = csv_join_fixture("huge.csv", ["id", "text"], [
    ["same", "月".repeat(100)],
  ])
  assert_true(join_contract(table, repeated).issue.contains("32 KiB"))
  let narrow = join_contract(table, repeated, fields=Some([1]))
  assert_eq(narrow.rows.length(), 512)
  assert_false(narrow.text.contains("月"))
}

///|
test "survey unpivot fixture retains source row and column lineage through the production join" {
  let input : String = web_call(test_module("fs"), "readFileSync", [
    web("../../fixtures/survey-unpivot.expected.json"),
    web("utf8"),
  ]).cast()
  let rows : Array[Array[String]] = @json.from_json(@json.parse(input))
  let answers = csv_join_fixture("answers.csv", rows[0], rows[1:].to_owned())
  let right = csv_join_fixture("criteria.csv", ["segment", "criterion"], [
    ["clinic", "time handoff"],
    ["lab", "repeat observation"],
  ])
  let joined = join_contract(
    answers,
    right,
    lk=4,
    mode="left",
    fields=Some([2]),
  )
  assert_eq(joined.matched, 4)
  assert_eq(joined.rows.map(row => row.values.last().unwrap()), [
    "time handoff", "time handoff", "repeat observation", "repeat observation",
  ])
  assert_eq(joined.rows.map(row => row.values[2:4].to_owned()), [
    ["2", "3"],
    ["2", "4"],
    ["3", "3"],
    ["3", "4"],
  ])
}

///|
test "bounded SHA256 agrees with the independent Node crypto digest at padding boundaries" {
  for size in [0, 1, 3, 55, 56, 63, 64, 65, 127, 128, 1024, 32768] {
    let bytes = Bytes::makei(size, i => (i * 71 % 256).to_byte())
    let hex = @hex.encode(bytes)
    assert_eq(csv_source_digest(hex), fixture_digest(hex))
  }
  let hex = brief_text_hex("月面,\"quote\"\r\n😀")
  assert_eq(csv_source_digest(hex), fixture_digest(hex))
  for invalid in ["0", "xx", "AA", "00".repeat(32769)] {
    assert_eq(csv_source_digest(invalid), "")
  }
}
