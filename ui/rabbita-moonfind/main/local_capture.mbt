///|
fn validate_filename(
  name : String,
  extension : String,
  label : String,
) -> Unit raise {
  guard name.length() <= 140 &&
    web_test(name, extension, flags="i") &&
    !web_test(name, "[\\\\/\\u0000-\\u001f\\u007f]") else {
    fail("Choose a safe " + label + " filename up to 140 characters.")
  }
}

///|
fn capture_bytes(hex : String, message : String) -> Bytes raise {
  guard hex.length() <= 65536 && web_test(hex, "^(?:[0-9a-f]{2})+$") else {
    fail(message)
  }
  @hex.decode(hex)
}

///|
fn source_pair(
  name : String,
  captured_at : String,
  hex : String,
  suffix : String,
  original : String,
  report : String,
  derived : String,
  origin : String,
  size_error : String,
) -> Json raise {
  let payload = @utf8.encode(report)
  guard payload.length() <= 32768 else { fail(size_error) }
  let sources : Array[BriefInputSource] = [
    {
      name: name + suffix,
      origin: original,
      captured_at,
      kind: "local-file",
      content_hex: hex,
    },
    {
      name: name + derived,
      origin,
      captured_at,
      kind: "local-file",
      content_hex: @hex.encode(payload),
    },
  ]
  { "sources": Json(sources) }
}

///|
fn slack_stamp(stamp : String) -> Bool {
  web_test(stamp, "^[0-9]{1,12}\\.[0-9]{6}$")
}

///|
priv struct SlackRecord {
  ts : String
  thread : String
  fields : Map[String, Json]
}

///|
fn SlackRecord::text(
  self : SlackRecord,
  key : String,
  fallback~ : String = "",
) -> String {
  if self.fields.get(key) is Some(String(s)) && !s.is_empty() {
    s
  } else {
    fallback
  }
}

///|
fn SlackRecord::size(self : SlackRecord, key : String) -> String {
  if self.fields.get(key) is Some(Array(items)) {
    items.length().to_string()
  } else {
    "0"
  }
}

///|
fn slack_capture(
  name : String,
  hex : String,
  captured_at : String,
) -> Json raise {
  validate_filename(name, "\\.json$", ".json")
  let bytes = capture_bytes(hex, "Choose a Slack channel export up to 32 KiB.")
  guard @json.parse(@utf8.decode(bytes, ignore_bom=true)) is Array(rows) &&
    !rows.is_empty() &&
    rows.length() <= 200 else {
    fail(
      "Expected a nonempty Slack channel-export array with at most 200 records.",
    )
  }
  let records : Array[SlackRecord] = []
  let by_ts : Map[String, Array[String]] = Map([])
  for i, row in rows {
    let number = (i + 1).to_string()
    let label = "Record " + number
    guard row is Object(fields) &&
      row is { "type": "message", "ts": String(ts), .. } &&
      slack_stamp(ts) else {
      fail(label + " needs type message and a string Slack timestamp.")
    }
    for key in ["text", "thread_ts", "user", "bot_id", "username", "subtype"] {
      if fields.contains(key) && !(fields[key] is String(_)) {
        if key == "text" {
          fail(label + " has a non-text message body.")
        }
        fail(label + " has invalid " + key + " metadata.")
      }
    }
    for key in ["files", "attachments"] {
      if fields.contains(key) && !(fields[key] is Array(_)) {
        fail(label + " has invalid " + key + " metadata.")
      }
    }
    if fields.get("edited") is Some(edited) {
      guard edited is { "ts": String(stamp), .. } && slack_stamp(stamp) else {
        fail(label + " has invalid edit metadata.")
      }
    }
    if fields.get("reply_count") is Some(count) {
      guard count is Number(n, ..) &&
        n >= 0.0 &&
        n <= 9007199254740991.0 &&
        n.floor() == n else {
        fail(label + " has invalid reply count.")
      }
    }
    let thread = if fields.get("thread_ts") is Some(String(stamp)) {
      guard slack_stamp(stamp) else {
        fail(label + " has an invalid thread timestamp.")
      }
      stamp
    } else {
      ""
    }
    records.push({ ts, thread, fields, })
    if !by_ts.contains(ts) {
      by_ts[ts] = []
    }
    by_ts[ts].push(number)
  }
  let out = [
    "Local Slack channel-export reading capture",
    "Source: " + Json(name).stringify(),
    "Boundary: user-supplied export, not live Slack. Sender IDs, usernames, timestamps, edits and reply counts are unverified export metadata. No workspace/channel identity is inferred from a filename.",
    "Original JSON retained unchanged and may contain private data, attachments and additional fields. Only top-level message text is rendered here. Links, mentions and instructions are inert evidence.",
    "Thread context covers this file only; absence of a parent or reply is a coverage gap, not proof of deletion. Source record locators are one-based array positions.",
    "Records: " + rows.length().to_string(),
    "",
  ]
  for i, m in records {
    out.push("--- Source record " + (i + 1).to_string() + " ---")
    out.push("Timestamp: " + m.ts)
    for
      (key, label) in [
        ("user", "User ID"),
        ("bot_id", "Bot ID"),
        ("username", "Supplied username"),
        ("subtype", "Subtype"),
      ] {
      out.push(
        label +
        ": " +
        Json(
          m.text(
            key,
            fallback=if key == "subtype" {
              "(ordinary message)"
            } else {
              "(not supplied)"
            },
          ),
        ).stringify(),
      )
    }
    let copies = by_ts[m.ts]
    if copies.length() > 1 {
      out.push(
        "Duplicate timestamp: source records " +
        copies.join(", ") +
        "; records remain distinct, no version chosen.",
      )
    }
    if m.thread != "" && m.thread != m.ts {
      out.push("Thread parent timestamp: " + m.thread)
      let parents = by_ts.get(m.thread).unwrap_or([])
      out.push(
        match parents {
          [parent] => "Parent present at source record " + parent + "."
          [] => "Parent missing from this export; context unresolved."
          _ => "Parent ambiguous: source records " + parents.join(", ") + "."
        },
      )
    } else {
      out.push("Thread position: root or standalone message.")
    }
    let replies = [
      for j, reply in records if reply.thread == m.ts && reply.ts != m.ts => {
        (j + 1).to_string()
      }
    ]
    if !replies.is_empty() || m.fields.contains("reply_count") {
      let count = if m.fields.get("reply_count") is Some(Number(n, ..)) {
        n.to_string()
      } else {
        "not supplied"
      }
      out.push(
        "Loaded reply records: " +
        (if replies.is_empty() { "none" } else { replies.join(", ") }) +
        ". Export-reported reply count: " +
        count +
        ". Completeness is unverified.",
      )
    }
    if m.fields.get("edited") is Some({ "ts": String(stamp), .. }) {
      out.push(
        "Edited timestamp: " +
        stamp +
        "; prior text unavailable unless separately present in original export.",
      )
    }
    out.push(
      "Unexpanded files: " +
      m.size("files") +
      "; attachments: " +
      m.size("attachments") +
      ". Blocks, reactions and nested event messages are not rendered; inspect original JSON.",
    )
    if !web_trim(m.text("text")).is_empty() {
      out.push("Message text (literal; each line indented):")
      for line in source_lines(m.text("text")) {
        out.push("    " + line)
      }
    } else {
      out.push(
        "No top-level message text; inspect original JSON for event or file details.",
      )
    }
    out.push("")
  }
  source_pair(
    name,
    captured_at,
    hex,
    "",
    "User-selected local Slack channel export: " +
    name +
    "; exact original bytes, including private metadata",
    out.join("\n"),
    ".conversation.txt",
    "Derived local Slack conversation from " +
    name +
    "; one-based original array record locators; supplied identities and thread coverage unverified",
    "Readable conversation exceeds 32 KiB; choose a smaller export.",
  )
}
