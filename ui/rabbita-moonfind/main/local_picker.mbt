///|
priv enum FilePurpose {
  Sources
  Notes
  JsonLines
  TranscriptFile
  Capture((String, String, String) -> String, String)
}

///|
fn cancelled_pick(purpose : FilePurpose) -> String {
  match purpose {
    Sources | Capture(_, _) => Json::object({ "sources": [] }).stringify()
    _ => Json::object({ "cancelled": true }).stringify()
  }
}

///|
fn pick_error(message : String) -> String {
  Json::object({ "error": message }).stringify()
}

///|
fn local_picker(
  accept : String,
  purpose : FilePurpose,
  done : (String) -> Unit,
  multiple~ : Bool = false,
) -> Unit {
  let mut finished = false
  let mut input = web_global("undefined")
  let finish = (raw : String) => {
    if finished {
      return
    }
    finished = true
    if purpose is Notes && web_defined(input) {
      ignore(
        web_try("", () => {
          ignore(web_call(input, "remove", []))
          ""
        }),
      )
    }
    done(raw)
  }
  let _ : @js.Value = @js.Error_::wrap(() => {
    input = web_call(web_global("document"), "createElement", [web("input")])
    input.set_with_string("type", "file")
    input.set_with_string("accept", accept)
    input.set_with_string("multiple", multiple)
    let once = try! @js.Value::from_json({ "once": true })
    let cancel = () => finish(cancelled_pick(purpose))
    let changed = () => {
      ignore(
        @js.Promise::from_async(() => {
          let result = read_picked_files(input, purpose) catch {
            err =>
              pick_error(
                (if purpose is Notes {
                  "Backup file could not be read. No notes changed. "
                } else {
                  ""
                }) +
                evidence_message(err),
              )
          }
          finish(result)
        }),
      )
    }
    ignore(
      web_call(input, "addEventListener", [web("cancel"), web(cancel), once]),
    )
    ignore(
      web_call(input, "addEventListener", [web("change"), web(changed), once]),
    )
    web_call(input, "click", [])
  }) catch {
    err => {
      finish(
        pick_error(
          (if purpose is Notes {
            "Backup file chooser failed. Paste the JSON instead. "
          } else {
            ""
          }) +
          evidence_message(err),
        ),
      )
      return
    }
  }
}

///|
async fn read_local_file(file : @js.Value) -> Bytes {
  let promise : @js.Promise[@js.Value] = @js.Error_::wrap(() => {
    web_call(file, "arrayBuffer", [])
  })
  let bytes : FixedArray[Byte] = @js.globalThis.new_with_string("Uint8Array", [
    promise.wait(),
  ])
  Bytes::from_array(bytes)
}

///|
fn checked_text(bytes : Bytes) -> String raise {
  let text = @utf8.decode(bytes)
  guard text
    .iter()
    .all(c => {
      c == '\n' ||
      c == '\t' ||
      c == '\r' ||
      (c.to_int() >= 32 && c.to_int() != 127)
    }) else {
    fail("Binary control bytes are unsupported.")
  }
  text
}

///|
fn captured_file(
  name : String,
  origin : String,
  bytes : Bytes,
) -> BriefInputSource {
  {
    name,
    origin,
    captured_at: brief_now(),
    kind: "local-file",
    content_hex: @hex.encode(bytes),
  }
}

///|
async fn read_picked_files(input : @js.Value, purpose : FilePurpose) -> String {
  let list : @js.Value = input.get_with_string("files")
  let count : Int32 = if web_defined(list) {
    list.get_with_string("length")
  } else {
    0
  }
  if count == 0 {
    return cancelled_pick(purpose)
  }
  let first : @js.Value = list.get_with_index(0)
  let size : Int32 = first.get_with_string("size")
  let original = web_attr(first, "name")
  let lower = original.to_lower()
  match purpose {
    Notes => {
      guard count == 1 && lower.has_suffix(".json") && size <= 1048576 else {
        fail("Choose one JSON backup no larger than 1 MiB.")
      }
      let bytes = read_local_file(first)
      guard bytes.length() <= 1048576 else { fail("Backup exceeds 1 MiB.") }
      Json::object({ "text": @utf8.decode(bytes) }).stringify()
    }
    Capture(process, message) => {
      guard count == 1 && size <= 32768 else { fail(message) }
      let bytes = read_local_file(first)
      guard bytes.length() <= 32768 else { fail(message) }
      process(original, @hex.encode(bytes), brief_now())
    }
    Sources => {
      let limit = "Choose at most 8 sources and 128 KiB total"
      guard count <= 8 else { fail(limit) }
      let mut total = 0
      let files : Array[@js.Value] = [
        for i in 0..<count => list.get_with_index(i)
      ]
      for file in files {
        let size : Int32 = file.get_with_string("size")
        total += size
        guard total <= 131072 else { fail(limit) }
      }
      total = 0
      let sources : Array[BriefInputSource] = []
      for file in files {
        let name = web_attr(file, "name")
        let size : Int32 = file.get_with_string("size")
        let extensions = [
          ".txt", ".md", ".csv", ".json", ".bib", ".ris", ".enw", ".nbib",
        ]
        guard extensions.iter().any(x => name.to_lower().has_suffix(x)) &&
          size <= 32768 else {
          fail(
            "Only UTF-8 text, Markdown, CSV, JSON, BibTeX, RIS, EndNote or PubMed NBIB tagged text up to 32 KiB each is supported",
          )
        }
        let bytes = read_local_file(file)
        total += bytes.length()
        guard bytes.length() <= 32768 && total <= 131072 else { fail(limit) }
        ignore(checked_text(bytes))
        sources.push(
          captured_file(name, "User-selected local file: " + name, bytes),
        )
      }
      Json::object({ "sources": @json.to_json(sources) }).stringify()
    }
    JsonLines | TranscriptFile => {
      let transcript = purpose is TranscriptFile
      guard count == 1 else {
        fail(
          if transcript {
            "Choose one WebVTT or SubRip transcript."
          } else {
            "Choose one JSONL evidence file."
          },
        )
      }
      let other = if transcript {
        lower.has_suffix(".vtt") || lower.has_suffix(".srt")
      } else {
        lower.has_suffix(".jsonl") || lower.has_suffix(".ndjson")
      }
      guard (other || lower.has_suffix(".txt")) && size <= 32768 else {
        fail(
          if transcript {
            "Choose one UTF-8 .vtt, .srt or .txt transcript up to 32 KiB."
          } else {
            "Choose one UTF-8 .jsonl, .ndjson or .txt JSONL up to 32 KiB."
          },
        )
      }
      let name = if other { original + ".txt" } else { original }
      guard name.length() <= 160 &&
        name
        .iter()
        .all(c => c != '/' && c != '\\' && c.to_int() >= 32 && c.to_int() != 127) else {
        fail(
          if transcript {
            "Use a safe transcript filename of at most 156 characters."
          } else {
            "Use a safe JSONL filename whose retained .txt name is at most 160 characters."
          },
        )
      }
      let bytes = read_local_file(first)
      guard bytes.length() <= 32768 else {
        fail(
          if transcript {
            "Transcript bytes exceed 32 KiB."
          } else {
            "JSONL bytes exceed 32 KiB."
          },
        )
      }
      ignore(checked_text(bytes))
      let origin = (if transcript {
          "User-selected timed transcript: "
        } else {
          "User-selected JSONL evidence file: "
        }) +
        original +
        "; exact original bytes retained as " +
        name
      Json::object({
        "source": @json.to_json(captured_file(name, origin, bytes)),
      }).stringify()
    }
  }
}
