///|
fn query_part() -> Request {
  {
    kind: "跨站查证",
    subject: "AX301",
    issuer: "AX301",
    topic: "",
    terms: ["module", "device", "driver"],
  }
}

///|
test "an index ranks unrelated publishers but is never a document" {
  let html = "<div class=\"result-content abc\"><a href=\"/go/v1/key\">Device AX301</a></div><div class=\"result-content\"><a href=\"https://alt.example/test.pdf\">Specification for a module AX301</a></div><div class=\"result-content\"><a href=\"https://wrong.test/\">Module AX302</a></div>"
  assert_eq(result_links(html, query_part()), [
    "https://alt.example/test.pdf", "/go/v1/key",
  ])
  assert_eq(destination("<a href=\"https://unrelated.example/\">help</a>"), "")
  assert_eq(
    destination(
      "<a class=\"destination cls\" href=\"https://new.example/driver/\">read</a>",
    ),
    "https://new.example/driver/",
  )
  assert_true(
    cross_document(
      query_part(),
      "https://alt.example/test.pdf",
      "Driver AX301C and XAX301, AX301-2.",
    )
    is None,
  )
  assert_true(
    cross_document(
      query_part(),
      "https://alt.example/test.pdf",
      "No details except AX301.",
    )
    is None,
  )
}

///|
test "preserve drawing heading, English word boundaries and real page number" {
  let body = "cover\u{000c}M302-A1 " +
    "abc ".repeat(80) +
    " Driver IC: AX301. 300 gate"
  guard cross_document(query_part(), "https://vendor.example/spec.pdf", body)
    is Some(
      {
        "passages": [{ "page": 2, "text": String(s), .. }],
        "issuer": "vendor.example",
        ..
      },
    ) else {
    fail("no match")
  }
  assert_true(s.contains("M302-A1") && s.contains("Driver IC: AX301"))
  assert_true(
    cross_document(
      query_part(),
      "https://vendor.example/table",
      "<html><title>module</title><script>AX301</script><table><tr><td>AX301C</td></tr></table></html>",
    )
    is None,
  )
  assert_true(
    cross_document(
      query_part(),
      "https://vendor.example/table",
      "<html><title>module</title><table><tr><td>Driver IC</td><td>NX120/AX301</td></tr></table></html>",
    )
    is Some(_),
  )
}

///|
async test "an unavailable index can still recover an earlier destination and replay it offline" {
  let root = @fs.tmpdir(prefix="recovery")
  defer @fs.rmdir(root, recursive=true)
  let q = query_part()
  let dir = root + "/origins/sources/" + book_key(q)
  let day = "2026-12-19"
  let url = "https://new.example/driver/"
  let cache = root + "/origins"
  let raw = "<html><title>Module</title><p>Module MX02 driver AX301</p></html>"
  ignore(read_index(cache, day, url, "document-layout", fn() { raw }))
  remember(dir, q, day, cross_document(q, url, raw).unwrap())
  @fs.write_file(cache + "/brave-hold-" + day, "paused")
  let packet = discover(root, day, Json(q), false)
  assert_true(
    packet
    is {
      "documents": [_],
      "trials": [{ "status": "原文", .. }],
      "failures": [_],
      "reused": [_],
      ..
    },
  )
  assert_eq(discover(root, day, Json(q), true), packet)
}

///|
async test "a second question reads another page in a cited PDF even when the search index is gone" {
  let root = @fs.tmpdir(prefix="sections")
  defer @fs.rmdir(root, recursive=true)
  let q = query_part()
  let day = "2026-12-19"
  let url = "https://new.example/M302.pdf"
  let cache = root + "/origins"
  let raw = "M302 module Driver: AX301\u{000c}M302 4. Process flow .........4\u{000c}Final process flow and machine type"
  ignore(read_index(cache, day, url, "document-layout", fn() { raw }))
  remember(
    cache + "/sources/" + book_key(q),
    q,
    day,
    cross_document(q, url, raw).unwrap(),
  )
  let request = {
    ..q,
    kind: "原件追读",
    subject: "M302",
    issuer: digest(raw),
    terms: ["process flow", "machine"],
  }
  let result = discover(root, day, Json(request), false)
  assert_true(
    result is { "documents": [{ "passages": [{ "page": 3, .. }], .. }], .. },
  )
  assert_eq(result, discover(root, day, Json(request), true))
  try
    discover(
      root,
      day,
      Json({ ..request, issuer: digest("another file"), }),
      false,
    )
  catch {
    _ => return
  } noraise {
    _ => fail("Accepted an unrecorded file")
  }
}

///|
test "OCR reports a company line from the letterhead rather than a page label" {
  assert_eq(
    letterhead("PAGE 1\n\nExample Panels Inc.\nApproval"),
    "Example Panels Inc.",
  )
  try letterhead("Page 6\nDriver IC: AX301") catch {
    _ => return
  } noraise {
    _ => fail("Mistook a part number for the company")
  }
}

///|
async test "re-rank a former index under a new question without a live search or trusting its snippet" {
  let root = @fs.tmpdir(prefix="second-look")
  defer @fs.rmdir(root, recursive=true)
  let cache = root + "/origins"
  let day = "2026-12-19"
  let company = "Example Brand"
  let topic = "original search"
  let index = "https://search.brave.com/search"
  let url = "https://example.com/factory/"
  let card = "<div class=\"result-content\"><a href=\"" +
    url +
    "\">" +
    company +
    " production line Site A</a></div>"
  ignore(read_index(cache, day, index, topic, fn() { card }))
  let body = "<html><title>Example Brand</title><div>" +
    "menu ".repeat(80) +
    "Example Brand production line Site B</div></html>"
  ignore(read_index(cache, day, url, "document-layout", fn() { body }))
  @fs.write_file(cache + "/brave-hold-" + day, "paused")
  let req : Json = {
    "subject": company,
    "topic": "factory",
    "issuer": "brand",
    "terms": ["production line"],
    "kind": "跨站查证",
    "prior": [topic],
  }
  let packet = discover(root, day, req, false)
  guard packet
    is {
      "documents": [{ "passages": [{ "text": String(actual), .. }], .. }],
      "failures": [_],
      ..
    } else {
    fail("Missing recovered page")
  }
  assert_true(actual.contains("Site B") && !actual.contains("Site A"))
}

///|
test "a table footnote beyond the first window survives a section read" {
  let request = { ..query_part(), terms: ["measurement", "meter:"], }
  let raw = "MX10 Measurement conditions " +
    "x ".repeat(240) +
    "Note 2 Meter: Lab Model 21"
  guard cross_document(
      request,
      "https://new.example/test.pdf",
      raw,
      sections=true,
    )
    is Some({ "passages": [{ "text": String(s), .. }], .. }) else {
    fail("Missing section")
  }
  assert_true(s.contains("Measurement") && s.contains("Lab Model 21"))
}
