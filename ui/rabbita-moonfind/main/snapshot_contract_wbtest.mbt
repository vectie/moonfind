///|
fn compare_fixture(
  left : String,
  right : String,
  fields~ : Array[String] = ["/id", "/value"],
  slot~ : Int32 = 2,
) -> String {
  fn descriptor(slot : Int32) -> Json {
    {
      "slot": slot,
      "name": "sample",
      "origin": "local",
      "captured_at": "synthetic",
      "kind": "local-file",
      "array_pointer": "",
    }
  }
  let meta : Json = {
    "brief_id": "fixture",
    "before": descriptor(1),
    "after": descriptor(slot),
  }
  json_evidence_compare_text(
    projected_input(left, fields),
    projected_input(right, fields),
    meta.stringify(),
  )
}

///|
fn read_comparison(raw : String) -> JsonEvidenceComparison raise {
  guard @json.parse(raw) is { "comparison": c, .. } else { fail(raw) }
  @json.from_json(c)
}

///|
test "snapshot keys preserve numeric spellings, exact decoded strings and booleans without case folding or normalization" {
  let text =
    #|[{"id":9007199254740993},{"id":9007199254740992},{"id":1},{"id":1.0},{"id":1e0},{"id":-0},{"id":0},{"id":"1"},{"id":true},{"id":"true"}]
  let same = read_comparison(compare_fixture(text, text))
  assert_eq(same.unchanged_fields, 10)
  let a =
    #|[{"id":"a\u0062"},{"id":"Cafe"},{"id":"café"},{"id":" x"},{"id":1}]
  let b =
    #|[{"id":"ab"},{"id":"cafe"},{"id":"cafe\u0301"},{"id":"x"},{"id":1.0}]
  let report = read_comparison(compare_fixture(a, b))
  assert_eq([report.added, report.removed, report.unchanged_fields], [4, 4, 1])
  assert_true(report.text.contains("a\\\\u0062"))
  assert_eq(read_comparison(compare_fixture("[]", "[]")).added, 0)
}

///|
test "snapshot errors reject duplicate, missing or invalid keys and unsupported source and field combinations" {
  let duplicate =
    #|[{"id":"a\u0062"},{"id":"ab"}]
  assert_true(
    compare_fixture(duplicate, "[]").contains(
      "Before records 1 and 2: duplicate string key",
    ),
  )
  assert_true(
    compare_fixture("[]", duplicate).contains(
      "After records 1 and 2: duplicate string key",
    ),
  )
  for
    invalid in [
      "{}", "{\"id\":null}", "{\"id\":{}}", "{\"id\":[]}", "{\"id\":\"\"}", "{\"id\":1,\"id\":2}",
      "1",
    ] {
    assert_rejected(compare_fixture("[" + invalid + "]", "[]"))
  }
  assert_true(
    compare_fixture("[{\"id\":null}]", "[]", fields=["/id/nested", "/a"]).contains(
      "key is blocked",
    ),
  )
  for fields in [["/id"], ["/id", "/a", "/a"], ["/id", "/a~2"], ["", "/v"]] {
    assert_rejected(compare_fixture("[]", "[]", fields~))
  }
  for slot in [0, 1, 9] {
    assert_rejected(compare_fixture("[]", "[]", slot~))
  }
}

///|
test "snapshot fields compare exact selected tokens including container layout and missing, blocked, null or empty" {
  let before =
    #|[{"id":1,"value":1.0},{"id":2,"value":"a\u0062"},{"id":3,"value":{"a":1,"b":2}},{"id":4,"value":[1, 2]}]
  let after =
    #|[{"id":1,"value":1e0},{"id":2,"value":"ab"},{"id":3,"value":{"b":2,"a":1}},{"id":4,"value":[1,2]}]
  assert_eq(read_comparison(compare_fixture(before, after)).changed, 4)
  let a =
    #|[{"id":1},{"id":2,"x":null},{"id":3,"x":{"v":null}},{"id":4,"x":{"v":""}}]
  let b =
    #|[{"id":1,"x":null},{"id":2,"x":{"v":null}},{"id":3,"x":{"v":""}},{"id":4,"x":{}}]
  assert_eq(
    read_comparison(compare_fixture(a, b, fields=["/id", "/x/v"])).changed,
    4,
  )
  let nested =
    #|[{"a/b":{"~key":["one"]},"":"empty member","__proto__":"ordinary"}]
  let report = read_comparison(
    compare_fixture(nested, nested, fields=["/a~1b/~0key/0", "/", "/__proto__"]),
  )
  assert_true(report.text.contains("/0/__proto__"))
  assert_true(report.text.contains("ordinary"))
}

///|
test "snapshot bounds keep all 1024 disjoint rows and reject overexpanded containers without truncation" {
  let left = Json([ for id in 0..<512 => { "id": id } ]).stringify()
  let right = Json([ for id in 512..<1024 => { "id": id } ]).stringify()
  let comparison = read_comparison(compare_fixture(left, right))
  assert_eq([comparison.added, comparison.removed], [512, 512])
  assert_true(comparison.text.contains("1023"))
  assert_eq(read_comparison(compare_fixture(left, left)).unchanged_fields, 512)
  let mut value = Json("\\".repeat(10000))
  for _ in 0..<8 {
    value = { "a": value }
  }
  let huge : Json = [{ "id": 1, "value": value }]
  let fields = ["/id"] + [ for i in 0..<8 => "/value" + "/a".repeat(i) ]
  let overflow = compare_fixture(huge.stringify(), huge.stringify(), fields~)
  assert_rejected(overflow)
  assert_true(overflow.contains("exceeds 1 MiB"))
}

///|
fn apply_actions(
  view : BriefView,
  actions : Array[JsonEvidenceMsg],
) -> BriefView {
  actions.fold(init=view, (current, action) => {
    json_records_apply(current, action)
  })
}

///|
async test "snapshot, selected CSV and NDJSON downloads match real Blob bytes and recover from failed clicks" {
  find_test_async(() => {
    let sources = [
      json_records_source(load_evidence_fixture("json-snapshot-before.json")),
      json_records_source(load_evidence_fixture("json-snapshot-after.jsonl")),
    ]
    let view = {
      ..initial_brief_view(),
      draft: { ..brief_fixture_draft(), sources, },
    }
    let fields = Json(["/interview/outcome", "/metrics/count"]).stringify()
    let selected = apply_actions(view, [
      Source(1),
      Pointer("/observations"),
      Explore,
      Search("clinic"),
      SelectMatching,
      CsvFields(fields),
      CompareSource(2),
      CompareLines(true),
      CompareField(1, "/id"),
      CompareField(2, fields),
    ])
    let report = json_evidence_comparison(selected)
    assert_eq(
      [report.added, report.removed, report.changed, report.unchanged_fields],
      [1, 1, 2, 1],
    )
    assert_false(report.text.contains("private_note"))
    for
      token in [
        "/observations/0", "9007199254740993", "9007199254740994", "\"source_line\": 3",
      ] {
      assert_true(report.text.contains(token))
    }
    let csv = json_evidence_csv(selected).text
    let ndjson = json_evidence_ndjson(selected)
    let exports : Array[(JsonEvidenceMsg, String, String, String)] = [
      (
        DownloadComparison,
        report.text,
        "moonfind-json-snapshot-comparison.json",
        "application/json",
      ),
      (DownloadCsv, csv, "moonfind-selected-fields.csv", "text/csv"),
      (
        DownloadNdjson,
        ndjson,
        "moonfind-selected-records.ndjson",
        "application/x-ndjson",
      ),
    ]
    let stale = {
      ..selected,
      draft: { ..view.draft, sources: [sources[1], sources[0]], },
    }
    for item in exports {
      let (action, content, name, mime) = item
      assert_true(json_records_apply(stale, action).error is Some(_))
      for mode in ["ok", "click", "create"] {
        begin_download_test(mode)
        defer end_download_test()
        let next = json_records_apply(selected, action)
        assert_eq(next.draft, view.draft)
        assert_eq(next.json_evidence, selected.json_evidence)
        if mode == "ok" {
          assert_eq(next.error, None)
          assert_eq(
            verify_download(
              @utf8.encode(content),
              name,
              mime + ";charset=utf-8",
              "MOONFIND_PROJECTION_EVIDENCE",
              receipt=name + ".receipt.json",
            ),
            "",
          )
        } else {
          assert_true(next.error.unwrap().contains("failed"))
        }
      }
    }
  })
}

///|
async test "lens, cohort and pair previews replace hidden selections and expire on field edits" {
  find_test_async(() => {
    let view = json_records_fixture()
    let hidden = apply_actions(view, [Toggle(1), Search("absent")])
    let lens = apply_actions(hidden, [
      LensPointer("/active"),
      ExploreLens,
      SelectLens("boolean"),
    ])
    assert_eq(lens.json_evidence.selected, [3])
    assert_eq(lens.json_evidence.query, "")
    assert_true(
      apply_actions(lens, [LensPointer("/segment"), SelectLens("boolean")]).error
      is Some(_),
    )
    let cohort = apply_actions(hidden, [
      CohortField(0, "/segment"),
      CohortField(1, "\"school\""),
      PreviewCohort,
      SelectCohort("match"),
    ])
    assert_eq(cohort.json_evidence.selected, [2])
    assert_eq(cohort.json_evidence.query, "")
    assert_true(
      apply_actions(cohort, [CohortAny(true), SelectCohort("match")]).error
      is Some(_),
    )
    let pairs = apply_actions(hidden, [
      PairPointer(0, "/segment"),
      PairPointer(1, "/note"),
      PreviewPairs,
      SelectPair(2),
    ])
    assert_eq(pairs.json_evidence.selected, [2])
    assert_eq(pairs.json_evidence.query, "")
    assert_true(
      apply_actions(pairs, [PairPointer(0, "/id"), SelectPair(1)]).error
      is Some(_),
    )
    assert_eq(pairs.draft, view.draft)
  })
}
