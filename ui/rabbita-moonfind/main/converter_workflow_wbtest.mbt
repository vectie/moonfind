///|
/// Run the same argument parser and writer used by the local converter CLI.
/// Feed each derived CSV into the current compiled explorer, including the
/// supplied intake response, then decode its exported selection independently.
async test "converter bundles reopen with exact source identity through current CSV import, filtering and extraction" {
  find_test_async(() => {
    let fs = test_module("fs")
    let tmp = web_call(test_module("os"), "tmpdir", []).to_string()
    let folder = web_call(fs, "mkdtempSync", [
      web(tmp + "/moonfind-conversion-"),
    ]).to_string()
    defer ignore(
      web_call(fs, "rmSync", [
        web(folder),
        try! @js.Value::from_json({ "recursive": true }),
      ]),
    )
    let cases = [
      ("append", "append", "append-east.csv", "appended.csv", 1, "WEST", [4, 5]),
      (
        "consolidate",
        "record-consolidation",
        "record-consolidation.csv",
        "consolidated.csv",
        6,
        "corrected",
        [2],
      ),
      (
        "correct",
        "cell-corrections",
        "cell-corrections.csv",
        "corrected.csv",
        2,
        "clinic",
        [2, 5],
      ),
      ("pivot", "pivot", "pivot-responses.csv", "pivoted.csv", 1, "002", [3]),
      (
        "recode",
        "category-recode",
        "category-recode.csv",
        "recoded.csv",
        4,
        "unanswered",
        [6],
      ),
      (
        "unpivot",
        "survey-unpivot",
        "survey-wide.csv",
        "answers.csv",
        4,
        "clinic",
        [2, 3],
      ),
      (
        "children",
        "child-observations",
        "child-observations.json",
        "observations.csv",
        8,
        "follow-up",
        [3, 5],
      ),
      (
        "children",
        "child-map-observations",
        "child-map-observations.json",
        "observations.csv",
        8,
        "10",
        [2, 6],
      ),
    ]
    let root = web_call(web_global("process"), "cwd", []).to_string() +
      "/../../fixtures/"
    for item in cases {
      let (tool, plan, input, file, column, query, expected) = item
      let out = folder + "/" + plan
      let paths = [
        if tool == "children" {
          "--json"
        } else {
          "--csv"
        },
        root + input,
      ]
      ignore(@conversion.run_converter([tool, "inspect", ..paths]))
      if tool == "append" {
        paths.push("--csv")
        paths.push(root + "append-west.csv")
      }
      let options = [..paths, "--plan", root + plan + "-plan.json"]
      let preview = @json.parse(
        @conversion.run_converter([tool, "preview", ..options]),
      )
      let cli = [tool, "convert", ..options, "--out-dir", out]
      ignore(@conversion.run_converter(cli))
      let refused = try {
        ignore(@conversion.run_converter(cli))
        false
      } catch {
        _ => true
      }
      assert_true(refused)
      let text = web_call(fs, "readFileSync", [
        web(out + "/" + file),
        web("utf8"),
      ]).to_string()
      let source = { ..json_records_source(text), name: file, }
      let parsed = parse_test_csv(source)
      guard preview is { "columns": columns, "rows": rows, .. } else {
        fail("Missing preview")
      }
      assert_eq(Json(parsed.columns), columns)
      assert_eq(Json(parsed.rows), rows)
      let view = extract_apply(
        { ..initial_brief_view(), generation: 5, pending: true, },
        Imported(5, Ok(parsed.to_json())),
      )
      assert_eq(view.error, None)
      let found = extract_apply(
        extract_apply(view, SearchColumn(column)),
        Filter(query),
      )
      let selected = extract_apply(found, SelectMatching)
      assert_eq(selected.csv.selected, expected)
      let result = parse_test_csv(
        json_records_source(csv_extract_text(selected.csv)),
      )
      assert_eq(result.columns, parsed.columns)
      assert_eq(
        result.rows.map(row => row.values),
        expected.map(n => parsed.rows[n - 2].values),
      )
    }
  })
}
