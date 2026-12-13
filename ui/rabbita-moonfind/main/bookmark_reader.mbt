///|
priv struct BookmarkToken {
  tag : String
  close : Bool
  value : String
  line : Int32
  attrs : Map[String, String]
}

///|
priv struct BookmarkList {
  tokens : Array[BookmarkToken]
  mut pos : Int32
  folders : Array[Json]
  bookmarks : Array[Json]
}

///|
fn bookmark_tokens(text : String) -> Array[BookmarkToken] raise {
  let reader : MarkupReader = {
    text,
    at: 0,
    nodes: 0,
    html: true,
    atom: false,
  }
  let tokens : Array[BookmarkToken] = []
  reader.skip()
  ignore(
    reader.match_prefix(
      "^<!DOCTYPE[ \\t\\n]+NETSCAPE-Bookmark-file-1[ \\t\\n]*>",
      "Expected the Netscape bookmark-export doctype",
      flags="i",
    ),
  )
  while reader.at < text.length() {
    reader.nodes += 1
    guard reader.nodes <= 4096 else {
      fail(reader.error("Bookmark export exceeds 4,096 tokens"))
    }
    let line = reader.line()
    if reader.consume("<!--") {
      reader.comment()
      continue
    }
    if !reader.consume("<") {
      tokens.push({
        tag: "",
        close: false,
        value: reader.plain(),
        line,
        attrs: Map([]),
      })
      continue
    }
    let close = reader.consume("/")
    let tag = reader
      .match_prefix(
        "^[A-Za-z][A-Za-z0-9]*", "Unsupported declaration or malformed HTML tag",
      )
      .to_upper()
    guard ["META", "TITLE", "H1", "DL", "P", "DT", "DD", "H3", "A", "HR"].contains(
      tag,
    ) else {
      fail(reader.error("Unsupported bookmark tag " + tag))
    }
    let attrs = reader.attributes(close)
    if reader.consume("/>") {
      guard tag == "META" || tag == "HR" else {
        fail(reader.error("Unsupported self-closing bookmark tag"))
      }
    } else if !reader.consume(">") {
      fail(reader.error("Malformed HTML tag"))
    }
    tokens.push({ tag, close, line, attrs, value: "", })
  }
  tokens
}

///|
fn BookmarkList::skip(self : BookmarkList) -> Unit {
  while self.pos < self.tokens.length() {
    let token = self.tokens[self.pos]
    if token.tag == "P" || (token.tag == "" && web_trim(token.value).is_empty()) {
      self.pos += 1
    } else {
      break
    }
  }
}

///|
fn BookmarkList::take(self : BookmarkList, tag : String, close : Bool) -> Bool {
  if self.tokens.get(self.pos) is Some(token) &&
    token.tag == tag &&
    token.close == close {
    self.pos += 1
    return true
  }
  false
}

///|
fn BookmarkList::plain(self : BookmarkList) -> String {
  let value = StringBuilder()
  while self.pos < self.tokens.length() && self.tokens[self.pos].tag == "" {
    value.write_string(self.tokens[self.pos].value)
    self.pos += 1
  }
  value.to_string()
}

///|
fn BookmarkList::label(self : BookmarkList, tag : String) -> String raise {
  let title = self.plain()
  guard self.take(tag, true) else {
    fail(
      "Expected plain text and closing " +
      tag +
      " tag. Escaped markup is supported; embedded elements are not.",
    )
  }
  title
}

///|
fn BookmarkList::description(self : BookmarkList) -> Json {
  let text = self.plain()
  ignore(self.take("DD", true))
  Json(web_replace(text, "\\n[ \\t]*$", ""))
}

///|
fn BookmarkList::headers(self : BookmarkList) -> Unit raise {
  self.skip()
  while self.pos < self.tokens.length() {
    let token = self.tokens[self.pos]
    if !(token.tag is ("META" | "TITLE" | "H1")) {
      break
    }
    self.pos += 1
    guard !token.close else { fail("Unexpected bookmark header close tag.") }
    if token.tag == "META" {
      let charset = token.attrs.get("CHARSET").unwrap_or("").to_lower()
      let content = token.attrs.get("CONTENT").unwrap_or("")
      if (charset != "" && charset != "utf-8") ||
        (
          web_test(content, "charset\\s*=", flags="i") &&
          !web_test(content, "charset\\s*=\\s*utf-8(?:\\s|;|$)", flags="i")
        ) {
        fail("Only UTF-8 bookmark exports are supported.")
      }
    } else {
      ignore(self.label(token.tag))
    }
    self.skip()
  }
}

///|
fn BookmarkList::folder(
  self : BookmarkList,
  path : Array[String],
  lines : Array[Int32],
  ids : Array[Int32],
) -> Unit raise {
  guard path.length() <= 16 else { fail("Bookmark folders exceed 16 levels.") }
  guard self.take("DL", false) else { fail("Expected a bookmark folder list.") }
  let mut target : Map[String, Json]? = None
  while true {
    self.skip()
    guard self.tokens.get(self.pos) is Some(token) else {
      fail("Unclosed bookmark folder list.")
    }
    if self.take("DL", true) {
      return
    }
    if self.take("DT", true) {
      continue
    }
    if self.take("DD", false) {
      guard target is Some(record) && record["description"] is Null else {
        fail("Description needs one preceding bookmark or folder.")
      }
      record["description"] = self.description()
      continue
    }
    if self.take("HR", false) {
      target = None
      continue
    }
    guard self.take("DT", false) else {
      fail(
        "Expected a bookmark or folder entry at HTML line " +
        token.line.to_string() +
        ".",
      )
    }
    self.skip()
    guard self.tokens.get(self.pos) is Some(entry) &&
      !entry.close &&
      entry.tag is ("H3" | "A" | "HR") else {
      fail("Expected A or H3 after DT.")
    }
    self.pos += 1
    if entry.tag == "HR" {
      target = None
      continue
    }
    let title = self.label(entry.tag)
    let attrs = entry.attrs
    let folder = entry.tag == "H3"
    let index = if folder {
      self.folders.length() + 1
    } else {
      self.bookmarks.length() + 1
    }
    let record : Map[String, Json] = Map([])
    record[if folder { "source_folder" } else { "source_bookmark" }] = Json(
      index,
    )
    record["source_line"] = Json(entry.line)
    record["title"] = Json(title)
    record["folder_path"] = Json(path)
    record["folder_source_lines"] = Json(lines)
    record["folder_ids"] = Json(ids)
    record["add_date"] = opt_attr(attrs, "ADD_DATE")
    record["last_modified"] = opt_attr(attrs, "LAST_MODIFIED")
    record["description"] = @json.null
    let known = if folder {
      ["ADD_DATE", "LAST_MODIFIED"]
    } else {
      ["HREF", "ADD_DATE", "LAST_MODIFIED", "TAGS", "LAST_VISIT"]
    }
    let extra = Json([ for key, _ in attrs if !known.contains(key) => key ])
    if !folder {
      guard attrs.get("HREF") is Some(href) && !web_trim(href).is_empty() else {
        fail(
          "Bookmark at HTML line " +
          entry.line.to_string() +
          " needs a nonempty HREF.",
        )
      }
      record["url"] = Json(href)
      record["tags"] = opt_attr(attrs, "TAGS")
      record["last_visit"] = opt_attr(attrs, "LAST_VISIT")
      record["unprojected_attributes"] = extra
      self.bookmarks.push(Json::object(record))
      guard self.bookmarks.length() <= 128 else {
        fail("Import at most 128 bookmarks.")
      }
      target = Some(record)
    } else {
      let child_path = [..path, title]
      record["path"] = Json(child_path)
      record["unprojected_attributes"] = extra
      self.folders.push(Json::object(record))
      guard self.folders.length() <= 128 else {
        fail("Import at most 128 folders.")
      }
      self.skip()
      if self.take("DT", true) {
        self.skip()
      }
      if self.take("DD", false) {
        record["description"] = self.description()
        self.skip()
      }
      self.folder(child_path, [..lines, entry.line], [..ids, index])
      target = None
    }
  }
}

///|
fn bookmark_capture(
  name : String,
  hex : String,
  captured_at : String,
) -> Json raise {
  guard web_test(name, "\\.html?$", flags="i") else {
    fail("Choose a saved .html or .htm bookmark export.")
  }
  guard hex.length() <= 65536 && web_test(hex, "^(?:[0-9a-fA-F]{2})*$") else {
    fail("Use a UTF-8 bookmark export up to 32 KiB.")
  }
  let text = transcript_correction_text(
    @utf8.decode(@hex.decode(hex), ignore_bom=true),
  )
  guard !text.contains("\u{0}") else {
    fail("NUL characters are unsupported in bookmark exports.")
  }
  let list : BookmarkList = {
    tokens: bookmark_tokens(text),
    pos: 0,
    folders: [],
    bookmarks: [],
  }
  list.headers()
  list.folder([], [], [])
  list.skip()
  guard list.pos == list.tokens.length() else {
    fail("Unexpected content after bookmark list.")
  }
  let capture : Json = {
    "contract_id": "moonfind.local-bookmark-capture.v1",
    "original_name": name,
    "original_capture_time": captured_at,
    "boundary": "Supplied local bookmark metadata, not destination contents or authenticated provenance. URLs and HTML text are inert. Folder paths are ordered title arrays; duplicate URLs and equal-named folders remain separate records. Dates retain supplied strings without validation or conversion. Unprojected attributes remain only in the exact original.",
    "folders": Json(list.folders),
    "bookmarks": Json(list.bookmarks),
  }
  source_pair(
    name,
    captured_at,
    hex,
    ".txt",
    "User-selected bookmark export: " +
    name +
    "; exact original HTML bytes retained as inert text",
    capture.stringify(indent=2),
    ".bookmarks.json",
    "Structured bookmark reading queue from " +
    name +
    "; supplied titles, folder paths, URLs and descriptions only; destinations not read",
    "Structured bookmark capture exceeds 32 KiB; use a smaller supplied export.",
  )
}
