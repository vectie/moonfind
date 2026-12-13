///|
#derive(ToJson, Eq)
priv struct Row {
  record_number : Int32
  values : Array[String]
}

///|
#derive(ToJson, Eq)
priv struct Table {
  columns : Array[String]
  rows : Array[Row]
}

///|
fn csv_bytes(table : Table) -> Bytes {
  let result = StringBuilder()
  fn write(values : Array[String]) {
    result.write_string(
      values
      .map(s => "\"" + s.replace_all(old="\"", new="\"\"") + "\"")
      .join(",") +
      "\r\n",
    )
  }
  write(table.columns)
  for row in table.rows {
    write(row.values)
  }
  @utf8.encode(result.to_string())
}

///|
fn parse_csv(bytes : Bytes) -> Table raise {
  guard bytes.length() > 0 && bytes.length() <= 32768 else {
    fail("CSV must be 1–32768 bytes")
  }
  let text = @utf8.decode(bytes, ignore_bom=true)
  let mut at = 0
  fn peek() -> Int32 {
    if at < text.length() {
      text.at(at).to_int()
    } else {
      -1
    }
  }
  fn field() -> String raise {
    if peek() != 34 {
      let start = at
      while !(peek() is (-1 | 44 | 13 | 10)) {
        guard peek() != 34 else { fail("CSV: quote inside an unquoted field") }
        at += 1
      }
      return text[start:at].to_owned()
    }
    let out = StringBuilder()
    at += 1
    while true {
      guard text[at:].find("\"") is Some(length) else {
        fail("CSV: unfinished quoted field")
      }
      out.write_string(text[at:at + length].to_owned())
      at += length + 1
      if peek() != 34 {
        break
      }
      out.write_char('"')
      at += 1
    }
    guard peek() is (-1 | 44 | 13 | 10) else {
      fail("CSV: expected separator after closing quote")
    }
    out.to_string()
  }
  fn record() -> Array[String] raise {
    let values = [field()]
    while peek() == 44 {
      at += 1
      guard values.length() < 32 else { fail("CSV: at most 32 columns") }
      values.push(field())
    }
    if peek() == 13 {
      at += 1
    }
    if peek() == 10 {
      at += 1
    }
    values
  }
  let columns = record()
  let seen : Set[String] = Set([])
  for name in columns {
    let identity = normalized(trimmed(name))
    guard !identity.is_empty() && !seen.contains(identity) else {
      fail("CSV: blank or ambiguous header names")
    }
    seen.insert(identity)
  }
  let rows : Array[Row] = []
  while at < text.length() {
    let values = record()
    let number = rows.length() + 2
    guard number <= 513 else { fail("CSV: at most 512 data records") }
    guard values.length() == columns.length() else {
      fail(
        "CSV: record \{number} has \{values.length()} fields; expected \{columns.length()}",
      )
    }
    rows.push({ record_number: number, values, })
  }
  { columns, rows, }
}

///|
fn checked_csv(table : Table) -> Bytes raise {
  let bytes = csv_bytes(table)
  guard bytes.length() <= 32768 else { fail("Derived CSV exceeds 32 KiB") }
  guard parse_csv(bytes) == table else {
    fail("Derived CSV did not round trip")
  }
  bytes
}

///|
fn Table::index(self : Table, name : String) -> Int32 raise {
  guard self.columns.search(name) is Some(i) else {
    fail("Choose an exact existing header: \{name}")
  }
  i
}
