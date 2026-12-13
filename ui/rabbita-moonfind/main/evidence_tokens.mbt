///|
/// Preserve source spelling and member order, even for numeric keys, duplicate
/// checks, and numbers outside the floating-point range.
priv struct Token {
  kind : String
  raw : String
  text : String
  members : Map[String, Token]
  items : Array[Token]
}

///|
fn evidence_result(run : () -> Json raise) -> String {
  run().stringify() catch {
    err => pick_error(evidence_message(err))
  }
}

///|
fn evidence_string(text : String) -> String raise {
  let value : @js.Value = @js.Error_::wrap(() => {
    web_call(web_global("JSON"), "parse", [web(text)])
  })
  guard value.is_string() else { fail("Expected a JSON string.") }
  value.cast()
}

///|
fn evidence_token(text : String) -> Token raise {
  // Validate syntax first. The scanner below records spans rather than using
  // the parsed number values or the browser's integer-key enumeration order.
  let _ : @js.Value = @js.Error_::wrap(() => {
    web_call(web_global("JSON"), "parse", [web(text)])
  })
  let mut at = 0
  fn peek() {
    if at < text.length() {
      text.at(at).to_int()
    } else {
      -1
    }
  }
  fn spaces() {
    while peek() is (32 | 9 | 13 | 10) {
      at += 1
    }
  }
  fn read_string() -> String raise {
    let start = at
    at += 1
    while at < text.length() {
      let ch = peek()
      at += 1
      if ch == 92 {
        at += 1
        continue
      }
      if ch == 34 {
        return evidence_string(text[start:at].to_owned())
      }
    }
    fail("Unclosed JSON string.")
  }
  fn read(depth : Int32) -> Token raise {
    guard depth <= 32 else { fail("JSON nesting exceeds 32 levels.") }
    spaces()
    let start = at
    let members : Map[String, Token] = Map([])
    let items : Array[Token] = []
    let mut value = ""
    let kind = match peek() {
      123 => {
        at += 1
        spaces()
        while peek() != 125 {
          let key = read_string()
          guard !members.contains(key) else {
            fail("Duplicate JSON object field: " + key)
          }
          spaces()
          at += 1
          members[key] = read(depth + 1)
          spaces()
          if peek() != 44 {
            break
          }
          at += 1
          spaces()
        }
        at += 1
        "object"
      }
      91 => {
        at += 1
        spaces()
        while peek() != 93 {
          items.push(read(depth + 1))
          spaces()
          if peek() != 44 {
            break
          }
          at += 1
        }
        at += 1
        "array"
      }
      34 => {
        value = read_string()
        "string"
      }
      _ => {
        while at < text.length() &&
              !(peek() is (32 | 9 | 13 | 10 | 44 | 93 | 125)) {
          at += 1
        }
        match text[start:at] {
          "null" => "null"
          "true" | "false" => "boolean"
          _ => "number"
        }
      }
    }
    let raw = text[start:at].to_owned()
    {
      kind,
      raw,
      text: if kind == "string" {
        value
      } else {
        raw
      },
      members,
      items,
    }
  }
  read(0)
}

///|
fn pointer_keys(value : String) -> Array[String] raise {
  if value.is_empty() {
    return []
  }
  guard value.length() <= 1024 && value.has_prefix("/") else {
    fail(
      "Use a JSON Pointer up to 1,024 UTF-16 units beginning with /, or an empty root pointer.",
    )
  }
  guard !web_test(value, "~(?![01])") else {
    fail("JSON Pointer escapes must be ~0 for ~ or ~1 for /.")
  }
  value[1:]
  .split("/")
  .map(s => {
    s.to_owned().replace_all(old="~1", new="/").replace_all(old="~0", new="~")
  })
  .collect()
}

///|
fn token_lookup(token : Token, keys : Array[String]) -> (String, Token?) {
  let mut current = token
  for key in keys {
    match current.kind {
      "object" => {
        guard current.members.get(key) is Some(child) else {
          return ("missing", None)
        }
        current = child
      }
      "array" => {
        guard web_test(key, "^(0|[1-9][0-9]*)$") else {
          return ("blocked", None)
        }
        let index = @string.parse_int(key) catch {
          _ => return ("missing", None)
        }
        guard current.items.get(index) is Some(child) else {
          return ("missing", None)
        }
        current = child
      }
      _ => return ("blocked", None)
    }
  }
  (
    if current.kind == "string" && current.text.is_empty() {
      "empty-string"
    } else {
      current.kind
    },
    Some(current),
  )
}

///|
let field_kinds : Array[String] = [
  "missing", "blocked", "null", "empty-string", "string", "number", "boolean", "array",
  "object",
]

///|
fn evidence_buckets(
  kinds : Array[String],
  blocked : Bool,
) -> Array[JsonEvidenceCoverageBucket] {
  [
    for kind in field_kinds if blocked || kind != "blocked" => {
      let records = [ for i, k in kinds if k == kind => i + 1 ]
      JsonEvidenceCoverageBucket::{ kind, count: records.length(), records, }
    }
  ]
}

///|
fn parse_evidence(
  hex : String,
  pointer : String,
  lines : Bool,
  field_pointer : String,
) -> Json raise {
  guard hex.length() <= 65536 && hex.length() % 2 == 0 else {
    fail("Use a valid UTF-8 JSON capture up to 32 KiB.")
  }
  let text = @utf8.decode(@hex.decode(hex), ignore_bom=true)
  let items : Array[Token] = []
  let numbers : Array[Int32] = []
  let pointers : Array[String] = []
  let field_keys = pointer_keys(field_pointer)
  let limit = "Explore at most 512 JSON records."
  let format = if lines {
    for index, line in transcript_correction_text(text).split("\n").collect() {
      if web_test(line.to_owned(), "^[ \\t]*$") {
        continue
      }
      let label = "Source line " + (index + 1).to_string() + ": "
      let item = evidence_token(line.to_owned()) catch {
        e => fail(label + evidence_message(e))
      }
      guard item.kind == "object" else {
        fail(label + "Each JSONL line must contain one object.")
      }
      items.push(item)
      numbers.push(index + 1)
      pointers.push("")
      guard items.length() <= 512 else { fail(label + limit) }
    }
    guard !items.is_empty() else { fail("No JSONL object records were found.") }
    "jsonl"
  } else {
    guard token_lookup(evidence_token(text), pointer_keys(pointer))
      is (_, Some(root)) else {
      fail("JSON Pointer does not identify a value in this capture.")
    }
    match root.kind {
      "object" => {
        for key, item in root.members {
          items.push(item)
          pointers.push(
            pointer +
            "/" +
            key.replace_all(old="~", new="~0").replace_all(old="/", new="~1"),
          )
        }
        "json-object"
      }
      "array" => {
        for i, item in root.items {
          items.push(item)
          pointers.push(pointer + "/" + i.to_string())
        }
        "json-array"
      }
      _ => fail("Choose a JSON array or keyed object of object records.")
    }
  }
  guard items.length() <= 512 else { fail(limit) }
  let columns : Array[String] = []
  for item in items {
    guard item.kind == "object" else {
      fail("Every array or keyed member record must be an object.")
    }
    for key, _ in item.members {
      if !columns.contains(key) {
        columns.push(key)
      }
      guard columns.length() <= 32 else {
        fail("Explore at most 32 distinct JSON fields.")
      }
    }
  }
  let rows : Array[JsonEvidenceRow] = []
  let values : Array[JsonEvidenceLensRow] = []
  for index, item in items {
    let record_number = index + 1
    let source_line = numbers.get(index).unwrap_or(0)
    let record_pointer = pointers[index]
    let cells : Array[JsonEvidenceCell] = columns.map(key => {
      match item.members.get(key) {
        Some(value) => { kind: value.kind, text: value.text, }
        None => { kind: "missing", text: "", }
      }
    })
    rows.push({
      record_number,
      source_line,
      pointer: record_pointer,
      raw: item.raw,
      cells,
    })
    if !field_pointer.is_empty() {
      let (kind, value) = token_lookup(item, field_keys)
      values.push({
        record_number,
        source_line,
        record_pointer,
        value_pointer: record_pointer + field_pointer,
        kind,
        text: value.map(x => x.text).unwrap_or(""),
        raw: value.map(x => x.raw).unwrap_or(""),
      })
    }
  }
  let table : JsonEvidenceTable = { format, columns, rows, }
  let result : Map[String, Json] = { "table": @json.to_json(table) }
  if !field_pointer.is_empty() {
    let lens : JsonEvidenceLens = {
      pointer: field_pointer,
      total: values.length(),
      rows: values,
      buckets: evidence_buckets(values.map(v => v.kind), true),
    }
    result["lens"] = @json.to_json(lens)
  }
  Json::object(result)
}

///|
/// Keep implementation source locations out of user-facing validation notices.
fn evidence_message(error : Error) -> String {
  match error {
    Failure(message) =>
      match message.split_once(" FAILED: ") {
        Some((_, detail)) => detail.to_owned()
        None => message
      }
    _ => error.to_string()
  }
}
