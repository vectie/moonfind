///|
test "publication AND registration must pass, projections ignore current metadata" {
  fn record(pubday : Json, deposit : Json) -> Json {
    {
      "DOI": "10.1117/1.001",
      "published": pubday,
      "created": deposit,
      "title": ["A sample process"],
      "author": [
        { "affiliation": [{ "name": "Institute", "modernId": "future-id" }] },
      ],
      "is-referenced-by-count": 88888,
      "abstract": "future abstract",
    }
  }
  let then : Json = { "date-parts": [[2006, 12, 31]] }
  let after : Json = { "date-parts": [[2007, 1, 1]] }
  guard paper(record(then, then), 2006, "process") is Some(row) else {
    fail("Lost publication")
  }
  assert_eq(row.orgs, ["Institute"])
  let json = ToJson::to_json(row).stringify()
  assert_false(json.contains("future"))
  assert_false(json.contains("88888"))
  assert_true(paper(record(then, after), 2006, "process") is None)
  assert_true(paper(record(after, then), 2006, "process") is None)
  assert_true(paper(record(then, "unknown"), 2006, "process") is None)
  assert_true(paper(record(then, then), 2006, "unrelated") is None)
}

///|
test "archive admits only the current snapshot and dated prior fiscal year" {
  let f : Filing = {
    ticker: "XX",
    issuer: "Fabrication Corp",
    fiscal: 2005,
    publicBy: 2006,
    signed: "January 31, 2006",
  }
  assert_true(eligible(f, 2006))
  assert_false(eligible(f, 2005))
  assert_false(eligible({ ..f, signed: "January 31, 2007", }, 2006))
  assert_false(eligible({ ..f, issuer: "", }, 2006))
  assert_false(eligible({ ..f, ticker: "../XY", }, 2006))
  assert_eq(
    relevant(clean_page("Two�word  \n term."), "word term"),
    Some("Two word term."),
  )
}
