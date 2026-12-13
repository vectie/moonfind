///|
/// Bounded local feed and bookmark grammars. Never mount supplied markup or
/// resolve links. XML rejects DTDs, custom entities and processing instructions.
priv struct MarkupReader {
  text : String
  html : Bool
  atom : Bool
  mut at : Int32
  mut nodes : Int32
}

///|
fn MarkupReader::line(self : MarkupReader) -> Int32 {
  self.text[:self.at].split("\n").count()
}

///|
fn MarkupReader::error(self : MarkupReader, info : String) -> String {
  info +
  (if self.html { " Near HTML line " } else { " At XML line " }) +
  self.line().to_string() +
  "."
}

///|
fn MarkupReader::starts(self : MarkupReader, s : String) -> Bool {
  self.text[self.at:].has_prefix(s)
}

///|
fn MarkupReader::consume(self : MarkupReader, s : String) -> Bool {
  if !self.starts(s) {
    return false
  }
  self.at += s.length()
  true
}

///|
fn MarkupReader::skip(self : MarkupReader) -> Unit {
  while self.at < self.text.length() &&
        self.text.at(self.at).to_int() is (9 | 10 | 13 | 32) {
    self.at += 1
  }
}

///|
fn MarkupReader::until(
  self : MarkupReader,
  terminator : String,
  message : String,
) -> String raise {
  let rest = self.text[self.at:]
  guard rest.find(terminator) is Some(end) else { fail(self.error(message)) }
  let value = rest[:end].to_owned()
  self.at += end + terminator.length()
  value
}

///|
fn MarkupReader::comment(self : MarkupReader) -> Unit raise {
  let value = self.until("-->", "Unclosed comment")
  guard self.html || (!value.contains("--") && !value.has_suffix("-")) else {
    fail(self.error("Malformed XML comment"))
  }
}

///|
fn MarkupReader::misc(self : MarkupReader) -> Unit raise {
  while true {
    self.skip()
    if !self.consume("<!--") {
      break
    }
    self.comment()
  }
}

///|
fn MarkupReader::match_prefix(
  self : MarkupReader,
  pattern : String,
  message : String,
  flags~ : String = "",
) -> String raise {
  guard web_match(self.text[self.at:].to_owned(), pattern, flags~).get(0)
    is Some(value) else {
    fail(self.error(message))
  }
  self.at += value.length()
  value
}

///|
fn MarkupReader::xml_name(self : MarkupReader) -> String raise {
  self.match_prefix(
    "^[A-Za-z_][A-Za-z0-9_.-]*(?::[A-Za-z_][A-Za-z0-9_.-]*)?", "Expected a supported ASCII XML name",
  )
}

///|
fn valid_xml_code(cp : Int32) -> Bool {
  cp is (9 | 10 | 13) ||
  (cp >= 32 && cp <= 0xd7ff) ||
  (cp >= 0xe000 && cp <= 0xfffd) ||
  (cp >= 0x10000 && cp <= 0x10ffff)
}

///|
fn MarkupReader::decode(self : MarkupReader, text : String) -> String raise {
  let out = StringBuilder()
  let mut at = 0
  while at < text.length() {
    let rest = text[at:]
    guard rest.find("&") is Some(index) else {
      out.write_string(rest.to_owned())
      break
    }
    out.write_string(rest[:index].to_owned())
    at += index + 1
    let entity = text[at:]
    let end = entity.find(";")
    if self.html &&
      (
        end is None ||
        !web_test(
          entity[:end.unwrap()].to_owned(),
          "^(?:#(?:[xX][0-9a-fA-F]+|[0-9]+)|[A-Za-z][A-Za-z0-9]*)$",
        )
      ) {
      out.write_char('&')
      continue
    }
    guard end is Some(n) else {
      fail(self.error("Only predefined and numeric XML entities are supported"))
    }
    let key = entity[:n].to_owned()
    at += n + 1
    match key {
      "amp" => out.write_char('&')
      "lt" => out.write_char('<')
      "gt" => out.write_char('>')
      "quot" => out.write_char('"')
      "apos" => out.write_char('\'')
      "nbsp" if self.html => out.write_char('\u{a0}')
      _ => {
        if self.html && !key.has_prefix("#") {
          fail(self.error("Unsupported named HTML entity &" + key + ";"))
        }
        guard self.html || web_test(key, "^#(?:[0-9]+|x[0-9a-fA-F]+)$") else {
          fail(
            self.error("Only predefined and numeric XML entities are supported"),
          )
        }
        let hex = key.has_prefix("#x") || key.has_prefix("#X")
        let cp = @string.parse_int(
          if hex {
            key[2:]
          } else {
            key[1:]
          },
          radix=if hex { 16 } else { 10 },
        ) catch {
          _ => -1
        }
        if self.html {
          guard cp > 0 && cp <= 0x10ffff && (cp < 0xd800 || cp > 0xdfff) else {
            fail(self.error("Invalid numeric HTML entity"))
          }
        } else if !valid_xml_code(cp) {
          fail(self.error("Invalid XML character reference"))
        }
        out.write_char(cp.to_char().unwrap())
      }
    }
  }
  out.to_string()
}

///|
fn MarkupReader::plain(self : MarkupReader) -> String raise {
  let rest = self.text[self.at:]
  let end = rest.find("<").unwrap_or(rest.length())
  let chunk = rest[:end].to_owned()
  guard self.html || !chunk.contains("]]>") else {
    fail(self.error("CDATA terminator outside CDATA"))
  }
  let value = self.decode(chunk)
  self.at += end
  value
}

///|
fn MarkupReader::attributes(
  self : MarkupReader,
  close : Bool,
) -> Map[String, String] raise {
  let attrs : Map[String, String] = Map([])
  while true {
    let before = self.at
    self.skip()
    if self.starts("/>") || self.starts(">") {
      break
    }
    guard !close && self.at != before else {
      fail(
        self.error(
          if self.html {
            "Malformed HTML tag"
          } else {
            "Separate XML attributes with whitespace"
          },
        ),
      )
    }
    let key = if self.html {
      self
      .match_prefix("^[A-Za-z_][A-Za-z0-9_:.-]*", "Malformed HTML attribute")
      .to_upper()
    } else {
      self.xml_name()
    }
    guard !attrs.contains(key) else {
      fail(
        self.error(
          if self.html {
            "Duplicate HTML attribute " + key
          } else {
            "Duplicate XML attribute"
          },
        ),
      )
    }
    let key_end = self.at
    self.skip()
    if !self.consume("=") {
      guard self.html else { fail(self.error("Expected attribute value")) }
      self.at = key_end
      attrs[key] = ""
      continue
    }
    self.skip()
    let quote = if self.consume("\"") {
      "\""
    } else if self.consume("'") {
      "'"
    } else {
      fail(
        self.error(
          if self.html {
            "Use quoted bookmark attributes"
          } else {
            "Quote XML attributes"
          },
        ),
      )
    }
    let raw = self.until(quote, "Unclosed attribute")
    guard self.html || !raw.contains("<") else {
      fail(self.error("Unescaped markup in XML attribute"))
    }
    attrs[key] = self.decode(
      if self.html {
        raw
      } else {
        web_replace(raw, "[\\t\\n\\r]", " ")
      },
    )
  }
  attrs
}

///|
fn opt_attr(values : Map[String, String], key : String) -> Json {
  values.get(key).map(v => Json(v)).unwrap_or(@json.null)
}

///|
priv struct FeedNode {
  tag : String
  expanded : String
  attrs : Map[String, String]
  children : Array[FeedNode]
  text : String
  line : Int32
}

///|
let atom_uri = "http://www.w3.org/2005/Atom|"

///|
let xml_uri = "http://www.w3.org/XML/1998/namespace"

///|
fn MarkupReader::element(
  self : MarkupReader,
  depth : Int32,
  parent : Map[String, String],
) -> FeedNode raise {
  self.nodes += 1
  guard depth <= 16 && self.nodes <= 4096 else {
    fail(
      self.error(
        (if self.atom { "Atom" } else { "RSS" }) +
        " XML exceeds 16 nesting levels or 4,096 elements",
      ),
    )
  }
  let line = self.line()
  guard self.consume("<") else { fail(self.error("Expected an XML element")) }
  let tag = self.xml_name()
  let attrs = self.attributes(false)
  let ns = parent.copy()
  let xmlns = "http://www.w3.org/2000/xmlns/"
  for key, value in attrs {
    if key == "xmlns" {
      guard self.atom || value.is_empty() else {
        fail(
          self.error(
            "Default XML namespaces are unsupported; use unnamespaced RSS 2.0",
          ),
        )
      }
      guard value != xml_uri && value != xmlns else {
        fail(self.error("Unsupported default namespace"))
      }
      ns[""] = value
    } else if key.has_prefix("xmlns:") {
      let prefix = key[6:].to_owned()
      guard !value.is_empty() &&
        prefix != "xmlns" &&
        value != xmlns &&
        (prefix == "xml") == (value == xml_uri) else {
        fail(self.error("Unsupported namespace binding"))
      }
      ns[prefix] = value
    }
  }
  fn expand(key : String, attr : Bool) -> String raise {
    if key.split_once(":") is Some((prefix, part)) {
      guard ns.get(prefix.to_owned()) is Some(uri) else {
        fail(self.error("Undeclared XML prefix"))
      }
      return uri + "|" + part.to_owned()
    }
    if self.atom {
      (if attr { "" } else { ns.get("").unwrap_or("") }) + "|" + key
    } else {
      key
    }
  }
  let full : Map[String, Bool] = Map([])
  for key, _ in attrs {
    if key == "xmlns" || key.has_prefix("xmlns:") {
      continue
    }
    let canonical = expand(key, true)
    guard !full.contains(canonical) else {
      fail(self.error("Duplicate expanded XML attribute"))
    }
    full[canonical] = true
  }
  let expanded = expand(tag, false)
  let children = []
  let content = StringBuilder()
  if !self.consume("/>") {
    guard self.consume(">") else { fail(self.error("Unclosed XML tag")) }
    while true {
      guard self.at < self.text.length() else {
        fail(self.error("Unclosed XML element"))
      }
      if self.consume("</") {
        let close = self.xml_name()
        self.skip()
        guard close == tag && self.consume(">") else {
          fail(self.error("Mismatched XML close tag"))
        }
        break
      } else if self.consume("<!--") {
        self.comment()
      } else if self.consume("<![CDATA[") {
        content.write_string(self.until("]]>", "Unclosed CDATA"))
      } else if self.starts("<!") || self.starts("<?") {
        fail(
          self.error(
            "DTD, entities and processing instructions are unsupported",
          ),
        )
      } else if self.starts("<") {
        children.push(self.element(depth + 1, ns))
      } else {
        content.write_string(self.plain())
      }
    }
  }
  { tag, expanded, attrs, children, text: content.to_string(), line, }
}

///|
fn feed_root(hex : String, atom : Bool) -> FeedNode raise {
  let label = if atom { "Atom" } else { "RSS" }
  let raw = @utf8.decode(
    capture_bytes(hex, "Choose one UTF-8 " + label + " feed up to 32 KiB."),
    ignore_bom=true,
  )
  guard raw.iter().all(c => valid_xml_code(c.to_int())) else {
    fail("Unsupported XML control character.")
  }
  let reader : MarkupReader = {
    text: transcript_correction_text(raw),
    html: false,
    atom,
    at: 0,
    nodes: 0,
  }
  if reader.starts("<?xml") {
    let declaration = reader.until("?>", "Unclosed XML declaration") + "?>"
    guard web_test(
      declaration, "^<\\?xml[ \\t\\n\\r]+version[ \\t\\n\\r]*=[ \\t\\n\\r]*(['\"])1\\.0\\1(?:[ \\t\\n\\r]+encoding[ \\t\\n\\r]*=[ \\t\\n\\r]*(['\"])[Uu][Tt][Ff]-8\\2)?(?:[ \\t\\n\\r]+standalone[ \\t\\n\\r]*=[ \\t\\n\\r]*(['\"])(?:yes|no)\\3)?[ \\t\\n\\r]*\\?>$",
    ) else {
      fail(reader.error("Only XML 1.0 UTF-8 declarations are supported"))
    }
  }
  reader.misc()
  guard !reader.starts("<!") && !reader.starts("<?") else {
    fail(
      reader.error("DTD, entities and processing instructions are unsupported"),
    )
  }
  let root = reader.element(1, { "xml": xml_uri })
  reader.misc()
  guard reader.at == reader.text.length() else {
    fail(reader.error("Unexpected content after " + label + " root"))
  }
  root
}
