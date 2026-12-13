///|
/// Drive the production selector with a real File and a controlled input
/// element. Wait for each callback and check that cancellation is idempotent.
async fn picker_reply(
  pick : ((String) -> Unit) -> Unit,
  accept : String,
  filename : String,
  text : String,
  mode : String,
) -> String {
  let old = fixture_property("document")
  defer fixture_restore("document", old)
  let limit = if accept == ".json,application/json" { 1048576 } else { 32768 }
  let payload = match mode {
    "binary" => b"\x00"
    "invalid-utf8" => b"\xff"
    "malformed-second-cue" =>
      @utf8.encode(
        text + "\r\nwrong\r\n00:00:20,000 --> 00:00:21,000\r\nbroken",
      )
    _ => @utf8.encode(text)
  }
  let file : @js.Value = @js.globalThis.new_with_string("File", [
    web(FixedArray::make(1, payload)),
    web(filename),
  ])
  let mut reads = 0
  let chosen = if mode is ("oversize" | "changed-size" | "read-failure") {
    let stub = try! @js.Value::from_json({
      "name": filename,
      "size": if mode == "oversize" {
        limit + 1
      } else {
        1
      },
    })
    stub.set_with_string("arrayBuffer", () => {
      reads += 1
      @js.Promise::from_async(() => {
        if mode == "read-failure" {
          fail("disk read failed")
        }
        let buffer : @js.Value = @js.globalThis.new_with_string("ArrayBuffer", [
          limit + 1,
        ])
        buffer
      })
    })
    stub
  } else {
    file
  }
  let input = @js.Object::new().to_value()
  let handlers : Map[String, () -> Unit] = Map([])
  input.set_with_string(
    "files",
    FixedArray::make(
      if mode == "empty" {
        0
      } else if mode == "multiple" {
        2
      } else {
        1
      },
      chosen,
    ),
  )
  input.set_with_string("addEventListener", (
    key : String,
    listener : () -> Unit,
  ) => handlers[key] = listener)
  input.set_with_string("remove", () => ())
  let mut clicks = 0
  input.set_with_string("click", () => {
    clicks += 1
    if mode == "click-failure" {
      fixture_error("click failed")
    }
    if mode == "cancel" {
      handlers["cancel"]()
      handlers["cancel"]()
    } else {
      handlers["change"]()
    }
  })
  let doc = @js.Object::new().to_value()
  let mut requested = ""
  doc.set_with_string("createElement", (tag : String) => {
    requested = tag
    input
  })
  fixture_set("document", doc)
  let replies = []
  pick(raw => replies.push(raw))
  for _ in 0..<100 {
    if !replies.is_empty() {
      break
    }
    @async.sleep(1)
  }
  assert_eq(requested, "input")
  assert_eq(web_attr(input, "type"), "file")
  assert_eq(web_attr(input, "accept"), accept)
  let multiple : Bool = input.get_with_string("multiple")
  assert_false(multiple)
  assert_eq(clicks, 1)
  if mode == "oversize" {
    assert_eq(reads, 0)
  }
  assert_eq(replies.length(), 1)
  replies[0]
}

///|
async fn exercise_source_picker(
  pick : ((String) -> Unit) -> Unit,
  accept : String,
  name : String,
  text : String,
) -> Unit {
  let old = fixture_property("fetch")
  defer fixture_restore("fetch", old)
  let mut calls = 0
  fixture_set(
    "fetch",
    web(() => {
      calls += 1
      fixture_error("Unexpected source network request")
    }),
  )
  for
    mode in [
      "valid", "cancel", "empty", "oversize", "wrong-extension", "read-failure",
      "multiple", "changed-size", "invalid-utf8",
    ] {
    let selected = if mode == "wrong-extension" { "other.pdf" } else { name }
    let result = @json.parse(picker_reply(pick, accept, selected, text, mode))
    match mode {
      "valid" => {
        guard result
          is {
            "sources": [
              { "content_hex": String(original), .. },
              { "content_hex": String(output), .. },
            ],
            ..
          } else {
          fail(result.stringify())
        }
        assert_eq(original, brief_text_hex(text))
        if accept == ".html,.htm" {
          assert_true(
            @json.parse(brief_source_preview(output))
            is { "bookmarks": [_, _, _, _], .. },
          )
        }
        if accept == ".rss,.xml" {
          assert_true(
            @json.parse(brief_source_preview(output))
            is { "items": [_, _, _], .. },
          )
        }
      }
      "cancel" | "empty" => assert_true(result is { "sources": [], .. })
      _ => assert_true(result is { "error": String(_), .. })
    }
  }
  assert_eq(calls, 0)
}

///|
async fn exercise_text_picker(
  pick : ((String) -> Unit) -> Unit,
  text : String,
  kind : String,
  consume~ : ((String) -> String)? = None,
) -> Unit {
  let (accept, base, extension, evidence, receipt) = match kind {
    "backup" =>
      (
        ".json,application/json", "backup", ".json", "MOONFIND_READING_EVIDENCE",
        "backup-picker-receipt.json",
      )
    "jsonl" =>
      (
        ".jsonl,.ndjson,.txt", "observations", ".ndjson", "MOONFIND_JSONL_EVIDENCE",
        "JSONL-picker-receipt.json",
      )
    "srt" =>
      (
        ".vtt,.srt,.txt", "interview", ".srt", "MOONFIND_SRT_EVIDENCE", "srt-picker-receipt.json",
      )
    _ =>
      (
        ".vtt,.srt,.txt", "interview", ".vtt", "MOONFIND_TRANSCRIPT_EVIDENCE", "transcript-picker-receipt.json",
      )
  }
  let modes = match kind {
    "backup" =>
      [
        "valid", "cancel", "empty", "oversize", "wrong-extension", "invalid-utf8",
        "read-failure", "click-failure", "changed-size",
      ]
    "srt" =>
      [
        "srt", "uppercase", "txt", "cancel", "invalid-utf8", "malformed-second-cue",
      ]
    _ =>
      [
        "valid-" + extension[1:].to_owned(),
        "valid-txt",
        "cancel",
        "empty",
        "oversize",
        "wrong-extension",
        "invalid-utf8",
        "read-failure",
        "click-failure",
        "changed-size",
        "bad-filename",
        "binary",
      ]
  }
  for mode in modes {
    let file = match mode {
      "wrong-extension" => base + ".pdf"
      "valid-txt" | "txt" => base + ".txt"
      "uppercase" => base + ".SRT"
      "bad-filename" => "x".repeat(157) + extension
      _ => base + extension
    }
    let raw = picker_reply(pick, accept, file, text, mode)
    let reply = @json.parse(raw)
    if mode == "cancel" || mode == "empty" {
      assert_true(reply is { "cancelled": true, .. })
      continue
    }
    if mode == "malformed-second-cue" {
      let failed = @json.parse(consume.unwrap()(raw))
      assert_true(
        failed is { "sources": Number(0, ..), "error": err, .. } &&
        !(err is Null),
        msg=failed.stringify(),
      )
      continue
    }
    if !mode.has_prefix("valid") && !(mode is ("srt" | "uppercase" | "txt")) {
      assert_true(reply is { "error": String(_), .. })
      continue
    }
    if kind == "backup" {
      guard reply is { "text": String(actual), .. } else {
        fail("Backup text missing")
      }
      assert_eq(actual, text)
      continue
    }
    let name = if file.has_suffix(".txt") { file } else { file + ".txt" }
    guard reply
      is {
        "source": {
          "name": String(actual),
          "origin": String(origin),
          "content_hex": String(hex),
          ..
        },
        ..
      } else {
      fail(raw)
    }
    assert_eq(actual, name)
    assert_true(origin.contains(file))
    assert_eq(hex, brief_text_hex(text))
    if consume is Some(reduce) {
      guard @json.parse(reduce(raw))
        is {
          "sources": Number(1, ..),
          "format": "subrip",
          "hex": String(bytes),
          "name": String(saved),
          ..
        } else {
        fail("Transcript reducer failed")
      }
      assert_eq(bytes, hex)
      assert_eq(saved, name)
    }
    save_fixture(evidence, "picker-" + mode + ".json", raw)
  }
  let summary : Json = {
    "cases": Json(modes),
    "completed": modes.length(),
    "real_file_blob": true,
    "document_boundary_controlled": true,
    "production_reducer": kind == "srt",
  }
  save_fixture(evidence, receipt, summary.stringify(indent=2))
}

///|
async test "email and Slack file selectors report cancellation, byte limits and read errors once" {
  find_test_async(() => {
    exercise_source_picker(
      done => email_source_choose(email_source_capture, done),
      ".eml",
      "local.eml",
      "Subject: Offline\n\nEvidence",
    )
    exercise_source_picker(
      done => slack_source_choose(slack_source_capture, done),
      ".json",
      "channel.json",
      "[{\"type\":\"message\",\"ts\":\"1.000000\",\"text\":\"fixture\"}]",
    )
  })
}
