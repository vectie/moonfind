///|
/// Retain token spans, including the independent span of each object member key.
priv struct Node {
  kind : String
  start : Int32
  end : Int32
  children : Array[Member]
}

///|
priv struct Member {
  key : String
  start : Int32
  end : Int32
  value : Node
}

///|
priv struct Document {
  text : String
  root : Node
  count : Int32
}

///|
fn parse_document(bytes : Bytes) -> Document raise {
  guard bytes.length() > 0 && bytes.length() <= 32768 else {
    fail("JSON must be 1–32768 bytes")
  }
  let text = @utf8.decode(bytes)
  let mut at = if text.has_prefix("\u{feff}") { 1 } else { 0 }
  let mut count = 0
  fn peek() -> Int32 {
    if at < text.length() {
      text.at(at).to_int()
    } else {
      -1
    }
  }
  fn spaces() {
    while peek() is (32 | 9 | 10 | 13) {
      at += 1
    }
  }
  fn quoted() -> String raise {
    let start = at
    guard peek() == 34 else { fail("Expected a string at UTF-16 offset \{at}") }
    at += 1
    while at < text.length() {
      let unit = peek()
      at += 1
      if unit == 34 {
        return string_value(@json.parse(text[start:at]))
      }
      if unit == 92 {
        at += 1
      }
    }
    fail("Unfinished JSON string at UTF-16 offset \{start}")
  }
  fn value(depth : Int32) -> Node raise {
    spaces()
    count += 1
    guard count <= 10000 else { fail("JSON exceeds 10000 values") }
    let start = at
    let children : Array[Member] = []
    let kind = if peek() is (123 | 91) {
      guard depth < 64 else { fail("JSON exceeds 64 nested containers") }
      let keyed = peek() == 123
      let closing = if keyed { 125 } else { 93 }
      at += 1
      spaces()
      let seen : Set[String] = Set([])
      if peek() != closing {
        while true {
          let begin = at
          let key = if keyed { quoted() } else { children.length().to_string() }
          let end = at
          if keyed {
            guard !seen.contains(key) else {
              fail("Duplicate JSON key " + Json(key).stringify())
            }
            seen.insert(key)
            spaces()
            guard peek() == 58 else {
              fail("Expected JSON colon at UTF-16 offset \{at}")
            }
            at += 1
          }
          let node = value(depth + 1)
          children.push({ key, start: begin, end, value: node, })
          spaces()
          if peek() != 44 {
            break
          }
          at += 1
          spaces()
        }
      }
      guard peek() == closing else {
        fail("Unclosed JSON container at UTF-16 offset \{at}")
      }
      at += 1
      if keyed {
        "object"
      } else {
        "array"
      }
    } else if peek() == 34 {
      ignore(quoted())
      "string"
    } else {
      while !(peek() is (-1 | 32 | 9 | 10 | 13 | 44 | 93 | 125)) {
        at += 1
      }
      guard at > start else {
        fail("Expected JSON value at UTF-16 offset \{at}")
      }
      match @json.parse(text[start:at], preserve_number_repr=true) {
        Null => "null"
        True | False => "boolean"
        Number(_, ..) => "number"
        _ => fail("Expected JSON scalar")
      }
    }
    { kind, start, end: at, children, }
  }
  let root = value(0)
  spaces()
  guard at == text.length() else {
    fail("Unexpected trailing content at UTF-16 offset \{at}")
  }
  { text, root, count, }
}

///|
fn escaped(key : String) -> String {
  key.replace_all(old="~", new="~0").replace_all(old="/", new="~1")
}

///|
fn pointer_tokens(pointer : String) -> Array[String] raise {
  if pointer.is_empty() {
    return []
  }
  guard pointer.length() <= 1024 && pointer.has_prefix("/") else {
    fail("JSON Pointer must start with / and fit 1024 units")
  }
  let tokens : Array[String] = []
  for part in pointer[1:].split("/") {
    let decoded = part
      .to_owned()
      .replace_all(old="~1", new="/")
      .replace_all(old="~0", new="~")
    guard escaped(decoded) == part.to_owned() else {
      fail("JSON Pointer escape must be ~0 or ~1")
    }
    tokens.push(decoded)
  }
  tokens
}

///|
fn Node::lookup(self : Node, pointer : String) -> Node? raise {
  let mut current = self
  for key in pointer_tokens(pointer) {
    guard current.kind is ("array" | "object") else {
      fail("JSON Pointer continues through a scalar")
    }
    if current.kind == "array" {
      guard !key.is_empty() &&
        (key == "0" || !key.has_prefix("0")) &&
        key.iter().all(ch => ch >= '0' && ch <= '9') else {
        fail("JSON Pointer array index must be canonical and zero-based")
      }
    }
    guard current.children.iter().filter(entry => entry.key == key).next()
      is Some(found) else {
      return None
    }
    current = found.value
  }
  Some(current)
}

///|
fn inspect_children(bytes : Bytes) -> Json raise {
  let doc = parse_document(bytes)
  let arrays : Array[Json] = []
  let maps : Array[Json] = []
  let mut n_arrays = 0
  let mut n_maps = 0
  fn visit(node : Node, pointer : String) -> Unit {
    let count = node.children.length()
    if node.kind == "array" {
      n_arrays += 1
    }
    if node.kind == "object" {
      n_maps += 1
    }
    if node.kind == "array" && arrays.length() < 64 {
      arrays.push({
        "pointer": pointer,
        "count": count,
        "first_child_types": Json(
          node.children.iter().take(8).map(c => c.value.kind).to_array(),
        ),
      })
    }
    if node.kind == "object" && maps.length() < 64 {
      maps.push({
        "pointer": pointer,
        "count": count,
        "first_keys": Json(
          node.children.iter().take(8).map(c => c.key).to_array(),
        ),
        "first_value_types": Json(
          node.children.iter().take(8).map(c => c.value.kind).to_array(),
        ),
      })
    }
    for entry in node.children {
      visit(entry.value, pointer + "/" + escaped(entry.key))
    }
  }
  visit(doc.root, "")
  {
    "contract_id": "moonfind.json-children-inspect.v1",
    "digest": digest(bytes),
    "bytes": bytes.length(),
    "root_type": doc.root.kind,
    "nodes": doc.count,
    "arrays": Json(arrays),
    "array_count": n_arrays,
    "inventory_shortened": n_arrays > arrays.length(),
    "maps": Json(maps),
    "map_count": n_maps,
    "map_inventory_shortened": n_maps > maps.length(),
  }
}
