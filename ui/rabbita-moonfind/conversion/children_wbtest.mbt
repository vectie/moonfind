///|
fn child_input(value : String) -> Input {
  { name: "synthetic.json", bytes: @utf8.encode(value), }
}

///|
fn scalar_contract(data : Input, keyed : Bool) -> Json raise {
  let name = if keyed { "child-map-observations" } else { "child-observations" }
  let fields : Json = if keyed {
    [
      { "scope": "key", "pointer": "", "name": "key" },
      { "scope": "value", "pointer": "", "name": "value" },
    ]
  } else {
    [{ "scope": "child", "pointer": "", "name": "value" }]
  }
  merge(plan(name), {
    "source_digest": digest(data.bytes),
    "parent_pointer": "",
    "child_mode": "scalars",
    "fields": fields,
  })
}

///|
test "child array and map observations retain exact raw tokens, typed missing values and ordered source spans" {
  for name in ["child-observations", "child-map-observations"] {
    let input = fixture(name + ".json")
    let original = @utf8.decode(input.bytes)
    let raw = plan(name)
    let bundle = children(input, raw)
    let table = parse_csv(bundle.files["observations.csv"])
    let keyed = name == "child-map-observations"
    let preview = object(bundle.preview)
    assert_eq(preview["skipped_parent_count"], Json(2))
    let records = entries(preview["lineage"], 4, 7)
    assert_eq(records.length(), table.rows.length())
    assert_eq(table.rows[0].values[9], "9007199254740993")
    assert_eq(table.rows[1].values[9], "1.2300e+02")
    assert_eq(table.rows[2].values[9], "-0")
    if keyed {
      assert_eq(table.rows.map(r => r.values[7]), [
        "\"10\"", "\"2\"", "\"a/b~\"", "\"\"", "\"10\"", "\"\\u0032\"", "\"a/b~\"",
      ])
      assert_eq(table.rows[2].values[4], "/studies/0/readings/a~1b~0")
      assert_eq(table.rows[4].values[9], "1e400")
    } else {
      assert_eq(table.rows[3].values[9], "1e400")
      assert_eq(table.rows[3].values[11], "\"\\u0061\"")
    }
    for i, record in records {
      let row = table.rows[i]
      let cells = entries(object(record)["cells"], 1, 13)
      for j, cell in cells {
        let spec = object(cell)
        let value = row.values[5 + 2 * j]
        assert_eq(Json(row.values[6 + 2 * j]), spec["kind"])
        if spec["span_utf16"] == @json.null {
          assert_eq(spec["kind"], Json("missing"))
          assert_eq(value, "")
        } else {
          let span : Array[Int32] = @json.from_json(spec["span_utf16"])
          assert_eq(value, original[span[0]:span[1]].to_owned())
        }
      }
    }
    let suffix = if keyed { "maps" } else { "arrays" }
    for state in ["empty", "missing"] {
      let policy : Map[String, Json] = Map([])
      policy[state + "_" + suffix] = Json("error")
      let blocked = children(input, merge(raw, Json(policy)))
      assert_true(blocked.files.is_empty())
      assert_eq(object(blocked.preview)["output_count"], @json.null)
      assert_eq(object(blocked.preview)["skipped_parent_count"], Json(1))
    }
  }
}

///|
test "scalar children and escaped map keys preserve BOM-relative UTF-16 spans and literal token spellings" {
  let source =
    #|[{"readings":[0,-0,1e400,1e-999999,"x","x",false,null]}]
  let input = child_input(source)
  let table = parse_csv(
    children(input, scalar_contract(input, false)).files["observations.csv"],
  )
  assert_eq(table.rows.map(row => row.values[5]), [
    "0", "-0", "1e400", "1e-999999", "\"x\"", "\"x\"", "false", "null",
  ])
  let raw =
    #|[{"🌒":"月","readings":{"\u0032":null,"a/b~":false,"":-0,"__proto__":"x"}}]
  let text = "\u{feff}\r\n" + raw
  let data = child_input(text)
  let result = children(data, scalar_contract(data, true))
  let table = parse_csv(result.files["observations.csv"])
  assert_eq(table.rows.map(row => row.values[4]), [
    "/0/readings/2", "/0/readings/a~1b~0", "/0/readings/", "/0/readings/__proto__",
  ])
  let first = entries(object(result.preview)["lineage"], 4, 4)[0]
  let key = entries(object(first)["cells"], 2, 2)[0]
  let span : Array[Int32] = @json.from_json(object(key)["span_utf16"])
  assert_eq(text[span[0]:span[1]].to_owned(), "\"\\u0032\"")
  assert_eq(object(key)["target"], Json("member_key"))
}

///|
test "children reject stale sources, unauthorized fields, wrong container kinds, scalar traversal and invalid arrays" {
  let data = fixture("child-map-observations.json")
  let raw = plan("child-map-observations")
  for
    bad in (
      [
        { "source_digest": "wrong" },
        { "children_pointer": "" },
        { "child_mode": "infer" },
        { "empty_maps": "omit" },
        { "parent_pointer": "#" },
        { "children_pointer": "/~x" },
        { "fields": [] },
        { "fields": [{ "scope": "key", "pointer": "", "name": "key" }] },
        { "fields": [{ "scope": "value", "pointer": "", "name": "v" }] },
        {
          "fields": [
            { "scope": "key", "pointer": "/nested", "name": "key" },
            { "scope": "value", "pointer": "", "name": "v" },
          ],
        },
        {
          "fields": [
            { "scope": "key", "pointer": "", "name": "é" },
            { "scope": "value", "pointer": "", "name": "e\u{301}" },
          ],
        },
        {
          "fields": [
            { "scope": "value", "pointer": "", "name": "parent_index" },
            { "scope": "key", "pointer": "", "name": "x" },
          ],
        },
      ] : Array[Json]) {
    rejected(() => children(data, merge(raw, bad)))
  }
  for
    s in [
      "null", "[1]", "[{\"readings\":null}]", "[{\"readings\":{}}]", "[{\"readings\":[{}]}]",
      "[{\"readings\":[[]]}]",
    ] {
    let value = child_input(s)
    rejected(() => children(value, scalar_contract(value, false)))
  }
  let child = parse_document(@utf8.encode("[{\"\":7}]")).root
  assert_true(child.lookup("/0/") is Some(_))
  assert_true(child.lookup("/0/missing/a") is None)
  for ptr in ["/00", "/-", "/1.0", "/0//nested", "/" + "a".repeat(1024)] {
    rejected(() => child.lookup(ptr))
  }
}

///|
test "JSON scanner rejects malformed input, duplicate decoded keys, unpaired Unicode and over-limit captures" {
  for
    value in [
      "",
      "null true",
      "[1,]",
      "{1:2}",
      "{\"a\":1,\"\\u0061\":2}",
      "{\"x\":true,}",
      "\"\\uD800\"",
      "\"\\uDFFF\"",
      "\"unfinished",
      "01",
      "-",
      "1e",
      "1.",
      "[}",
      "[".repeat(65) + "]".repeat(65),
      "[" + [ for _ in 0..<10000 => "1" ].join(",") + "]",
      " ".repeat(32768) + "[]",
    ] {
    rejected(() => parse_document(@utf8.encode(value)))
  }
  rejected(() => parse_document(b"\xff"))
  let doc = parse_document(@utf8.encode("[".repeat(64) + "0" + "]".repeat(64)))
  assert_eq(doc.count, 65)
  let inventory = object(
    inspect_children(
      @utf8.encode("[" + [ for _ in 0..<100 => "{\"x\":[]}" ].join(",") + "]"),
    ),
  )
  assert_eq(inventory["array_count"], Json(101))
  assert_eq(inventory["map_count"], Json(100))
  assert_eq(inventory["inventory_shortened"], Json(true))
  assert_eq(inventory["map_inventory_shortened"], Json(true))
  ignore(entries(inventory["arrays"], 64, 64))
  ignore(entries(inventory["maps"], 64, 64))
}

///|
test "expansion and provenance caps refuse complete outputs rather than silently shortening" {
  let too_many = child_input("[" + [ for _ in 0..<513 => "{}" ].join(",") + "]")
  rejected(() => children(too_many, scalar_contract(too_many, false)))
  for count in [100, 513] {
    let items = child_input(
      "[{\"readings\":[" + [ for _ in 0..<count => "0" ].join(",") + "]}]",
    )
    rejected(() => children(items, scalar_contract(items, false)))
  }
  let big = child_input(
    "[{\"name\":\"" + "月".repeat(6000) + "\",\"readings\":[1,2]}]",
  )
  let fields : Json = [
    { "scope": "parent", "pointer": "/name", "name": "label" },
    { "scope": "child", "pointer": "", "name": "value" },
  ]
  rejected(() => {
    children(big, merge(scalar_contract(big, false), { "fields": fields }))
  })
}
