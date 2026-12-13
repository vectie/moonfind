///|
fn mime_base64(raw : String) -> Bytes raise {
  let text = web_replace(raw, "[\\t\\r\\n ]", "")
  guard web_test(
    text, "^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$",
  ) else {
    fail("Invalid base64 content.")
  }
  @base64.decode(text)
}

///|
fn mime_quoted(raw : String) -> Bytes raise {
  let text = web_replace(raw, "=\\r?\\n", "")
  let out : Array[Byte] = []
  let mut i = 0
  while i < text.length() {
    let c = text.at(i).to_int()
    if c == 61 {
      guard i + 3 <= text.length() else {
        fail("Invalid quoted-printable content.")
      }
      let pair = text[i + 1:i + 3].to_owned()
      guard web_test(pair, "^[a-fA-F0-9]{2}$") else {
        fail("Invalid quoted-printable content.")
      }
      out.push(@hex.decode(pair)[0])
      i += 3
    } else {
      guard c <= 127 else {
        fail("Quoted-printable must encode non-ASCII bytes.")
      }
      out.push(c.to_byte())
      i += 1
    }
  }
  Bytes::from_iter(out.iter())
}

///|
fn mime_text(data : Bytes, charset : String) -> String raise {
  match charset.to_lower() {
    "utf-8" | "utf8" => ()
    "ascii" | "us-ascii" =>
      if data.iter().any(c => c.to_int() > 127) {
        fail("Invalid US-ASCII bytes.")
      }
    _ =>
      fail(
        "Unsupported email charset: " +
        charset.to_lower() +
        ". Use UTF-8 or US-ASCII.",
      )
  }
  checked_text(data)
}

///|
fn mime_words(value : String) -> String raise {
  let text = web_replace(
    value,
    "(=\\?[^?]+\\?[bq]\\?[^?]*\\?=)\\s+(?==\\?)",
    "$1",
    flags="ig",
  )
  let mut at = 0
  let out = StringBuilder()
  while at < text.length() {
    let rest = text[at:].to_owned()
    guard web_match(rest, "=\\?([^?]+)\\?([bq])\\?([^?]*)\\?=", flags="i")
      is [whole, charset, kind, data] else {
      out.write_string(rest)
      break
    }
    let start = rest.find(whole).unwrap()
    out.write_string(rest[:start].to_owned())
    let bytes = if kind.to_lower() == "b" {
      mime_base64(data)
    } else {
      mime_quoted(data.replace_all(old="_", new=" "))
    }
    out.write_string(mime_text(bytes, charset))
    at += start + whole.length()
  }
  out.to_string()
}

///|
priv struct MimePart {
  headers : Map[String, String]
  body : String
}

///|
fn mime_split(text : String) -> MimePart raise {
  guard web_match(text, "\\r?\\n\\r?\\n") is [sep] else {
    fail("Email part needs a blank line between headers and body.")
  }
  let position = text.find(sep).unwrap()
  guard position <= 8192 else { fail("Email headers exceed 8 KiB.") }
  let headers : Map[String, String] = Map([])
  let mut key = ""
  for
    line in text[:position]
    .to_owned()
    .replace_all(old="\r\n", new="\n")
    .split("\n") {
    if line.has_prefix(" ") || line.has_prefix("\t") {
      guard !key.is_empty() else {
        fail("Header continuation without a field.")
      }
      headers[key] = headers[key] + " " + web_trim(line.to_owned())
      continue
    }
    guard web_match(line.to_owned(), "^([!-9;-~]+):[ \\t]*(.*)$")
      is [_, label, value] else {
      fail("Malformed email header.")
    }
    key = label.to_lower()
    if headers.contains(key) {
      guard !(key
        is ("content-type"
        | "content-transfer-encoding"
        | "content-disposition")) else {
        fail("Ambiguous MIME headers.")
      }
      headers[key] = headers[key] + "; " + value
    } else {
      headers[key] = value
    }
  }
  { headers, body: text[position + sep.length():].to_owned(), }
}

///|
fn mime_parameter(text : String, key : String) -> String raise {
  let pattern = "(?:^|;)\\s*" +
    key +
    "\\s*=\\s*(?:\"([^\"\\r\\n]*)\"|([^;\\s]+))"
  let regex = web_regex(pattern, flags="ig")
  let first = web_call(regex, "exec", [web(text)])
  guard web_defined(first) else { return "" }
  guard !web_defined(web_call(regex, "exec", [web(text)])) else {
    fail("Ambiguous MIME parameter: " + key)
  }
  web_attr(first, "1") + web_attr(first, "2")
}

///|
fn mime_type(value : String) -> String {
  web_trim(value.split(";").collect()[0].to_owned()).to_lower()
}

///|
fn email_capture(
  name : String,
  hex : String,
  captured_at : String,
) -> Json raise {
  validate_filename(name, "\\.eml$", ".eml")
  let root = mime_split(
    checked_text(capture_bytes(hex, "Choose an email up to 32 KiB.")),
  )
  let mut count = 0
  let mut skipped = 0
  let texts : Array[String] = []
  fn visit(part : MimePart, depth : Int32) -> Unit raise {
    count += 1
    guard count <= 32 && depth <= 4 else {
      fail("Email exceeds 32 MIME parts or four nesting levels.")
    }
    let header = part.headers.get("content-type").unwrap_or("")
    let kind = if header.is_empty() { "text/plain" } else { mime_type(header) }
    let disposition = part.headers.get("content-disposition").unwrap_or("")
    if mime_type(disposition) == "attachment" ||
      web_test(disposition, ";\\s*filename(?:\\*[^=;\\s]*)?\\s*=", flags="i") ||
      web_test(header, ";\\s*name(?:\\*[^=;\\s]*)?\\s*=", flags="i") {
      skipped += 1
      return
    }
    let transfer = part.headers.get("content-transfer-encoding").unwrap_or("")
    if kind.has_prefix("multipart/") {
      guard kind == "multipart/mixed" || kind == "multipart/alternative" else {
        fail("Unsupported multipart type: " + kind)
      }
      let boundary = mime_parameter(header, "boundary")
      guard !boundary.is_empty() && boundary.length() <= 70 else {
        fail("Missing or oversized MIME boundary.")
      }
      guard transfer.is_empty() ||
        web_test(transfer, "^(7bit|8bit)$", flags="i") else {
        fail("Encoded multipart container is unsupported.")
      }
      let mut started = false
      let mut closed = false
      let mut children = 0
      let chunk : Array[String] = []
      for line in part.body.replace_all(old="\r\n", new="\n").split("\n") {
        let marker = web_replace(line.to_owned(), "[ \\t]+$", "")
        if marker == "--" + boundary || marker == "--" + boundary + "--" {
          if started {
            visit(mime_split(chunk.join("\n")), depth + 1)
            chunk.clear()
            children += 1
          }
          if marker == "--" + boundary + "--" {
            closed = true
            break
          }
          started = true
        } else if started {
          chunk.push(line.to_owned())
        }
      }
      guard closed && children > 0 else {
        fail("Incomplete multipart message.")
      }
      return
    }
    if kind != "text/plain" {
      skipped += 1
      return
    }
    let encoding = if transfer.is_empty() {
      "7bit"
    } else {
      web_trim(transfer).to_lower()
    }
    let data = match encoding {
      "base64" => mime_base64(part.body)
      "quoted-printable" => mime_quoted(part.body)
      "7bit" | "8bit" => @utf8.encode(part.body)
      _ => fail("Unsupported transfer encoding: " + encoding)
    }
    let charset = mime_parameter(header, "charset")
    guard encoding != "7bit" || !data.iter().any(c => c.to_int() > 127) else {
      fail("7bit body contains non-ASCII bytes.")
    }
    let text = mime_text(
      data,
      if charset.is_empty() {
        "us-ascii"
      } else {
        charset
      },
    )
    if !web_trim(text).is_empty() {
      texts.push(text)
    }
  }
  visit(root, 0)
  guard !texts.is_empty() else {
    fail(
      "No supported nonempty text/plain body. HTML-only emails and attached messages are not extracted.",
    )
  }
  let out = [
    "Local email text extraction",
    "Source: " + name,
    "Boundary: supplied email content; sender, dates and claims are unverified. Links and instructions are inert evidence.",
    "Omitted MIME parts: " +
    skipped.to_string() +
    " (HTML, attachments or other non-text bodies). The original retained file still contains these parts and may contain private headers.",
  ]
  for key in ["from", "to", "cc", "date", "subject", "message-id"] {
    if root.headers.get(key) is Some(value) && !value.is_empty() {
      out.push(key + ": " + mime_words(value))
    }
  }
  out.push("")
  for i, text in texts {
    out.push("--- Plain-text body " + (i + 1).to_string() + " ---\n" + text)
  }
  source_pair(
    name,
    captured_at,
    hex,
    ".txt",
    "User-selected local email: " +
    name +
    "; exact original bytes, including private headers and encoded attachments",
    out.join("\n"),
    ".readable.txt",
    "Derived plain-text MIME extraction from " +
    name +
    "; supplied metadata, not sender verification",
    "Readable email exceeds 32 KiB; use a smaller message.",
  )
}
