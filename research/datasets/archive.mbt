///|
/// Immutable disclosure records are the only entry points. Do not use the
/// calling product's journal, previous excerpts, URLs or reader versions.
priv struct Volume {
  source : Material
  pages : Array[String]
}

///|
priv struct Library {
  volumes : Array[Volume]
  catalog : Array[Material]
  rejected : Int32
  unmapped : Int32
  fingerprint : String
}

///|
fn break_pages(s : String) -> Array[String] {
  let pages = s.split("\u{000c}").map(p => p.to_owned()).to_array()
  if pages.last() is Some(p) && p.is_blank() {
    ignore(pages.pop())
  }
  pages
}

///|
async fn local_volume(root : String, m : Material) -> Volume {
  let bytes = original_pdf(root + "/origins/attachments", m.url)
  let hash = @crypto.bytes_to_hex_string(@crypto.sha256(bytes))
  let read = @shell.Cmd(
    "pdftotext",
    ["-layout", "-enc", "UTF-8", "-", "-"],
    stdin=Binary(bytes),
  ).output(timeout_ms=24000, max_output_bytes=12000000)
  read.check()
  {
    source: { ..m, kind: "PDF", hash, text: "", },
    pages: break_pages(read.stdout()),
  }
}

///|
async fn library(root : String) -> Library {
  let dir = root + "/disclosures"
  let folder = root + "/origins/attachments"
  let pdfs = Set([])
  if @fs.exists(folder) {
    for name in @fs.readdir(folder, sort=true) {
      if name.strip_suffix(".pdf") is Some(key) && is_digest(key.to_owned()) {
        pdfs.insert(key.to_owned())
      }
    }
  }
  let text = Map([])
  let files = Map([])
  let mut rejected = 0
  let fingerprints = []
  for key in @fs.readdir(dir, sort=true) {
    if !is_digest(key) {
      continue
    }
    let path = dir + "/" + key
    if !@fs.exists(path + ".sha256") || @fs.file_size(path) > 2000000L {
      rejected += 1
      continue
    }
    let raw = @fs.read_file(path).text() catch {
      _ => {
        rejected += 1
        continue
      }
    }
    let hash = @fs.read_file(path + ".sha256").text()
    if hash != digest(raw) {
      rejected += 1
      continue
    }
    fingerprints.push(key + hash)
    if raw.has_prefix("{") {
      let batch = api_rows(raw, "") catch { _ => continue }
      for row in batch {
        files[digest(row.url)] = row
      }
    } else if raw.contains("\u{000c}") {
      text[key] = (hash, raw)
    }
  }
  let volumes = []
  let catalog = []
  for key, m in files {
    catalog.push(m)
    if pdfs.contains(key) && @fs.exists(folder + "/" + key + ".pdf.sha256") {
      let book = local_volume(root, m) catch {
        _ => {
          rejected += 1
          continue
        }
      }
      fingerprints.push(key + book.source.hash)
      volumes.push(book)
      pdfs.remove(key)
    } else if text.get(key) is Some((hash, body)) {
      volumes.push(Volume::{
        source: { ..m, hash, text: "", kind: "正文", },
        pages: break_pages(body),
      })
    }
    text.remove(key)
  }
  volumes.sort_by((a, b) => b.source.url.compare(a.source.url))
  catalog.sort_by((a, b) => b.url.compare(a.url))
  fingerprints.sort()
  {
    volumes,
    catalog,
    rejected,
    unmapped: pdfs.length() + text.length(),
    fingerprint: digest(fingerprints.join("")),
  }
}

///|
#derive(ToJson)
priv struct LedgerRow {
  ordinal : Int32
  name : String
  unit : String
  count : Int32
  page : Int32
  line : Int32
  raw : String
  section : String
}

///|
priv struct Ledger {
  volume : Int32
  rows : Array[LedgerRow]
  total : Int32?
  total_line : String
  total_page : Int32
  context : String
}

///|
/// Infer a counted line from the serial and aligned quantity, unit cost
/// and extended cost. The original row is kept even if a reader ignores it.
fn numeric_token(s : String) -> Bool {
  let v = s.replace_all(old=",", new="")
  let parts = v.split(".").to_array()
  parts.length() <= 2 && parts.iter().all(x => digits(x.to_owned()))
}

///|
fn line_item(
  s : String,
  page : Int32,
  idx : Int32,
  heading : String,
) -> LedgerRow? {
  let t = collapse(s).split(" ").map(x => x.to_owned()).to_array()
  let n = t.length()
  guard n >= 6 &&
    digits(t[0]) &&
    digits(t[n - 3]) &&
    !numeric_token(t[n - 4]) &&
    t[n - 4].length() <= 4 &&
    numeric_token(t[n - 2]) &&
    numeric_token(t[n - 1]) else {
    return None
  }
  let serial = @string.parse_int(t[0]) catch { _ => return None }
  let count = @string.parse_int(t[n - 3]) catch { _ => return None }
  guard serial > 0 && count > 0 && count < 10000000 else { return None }
  Some({
    ordinal: serial,
    name: t[1:n - 4].to_owned().join(" "),
    unit: t[n - 4],
    count,
    page,
    line: idx,
    raw: s,
    section: heading,
  })
}

///|
fn ledger_sum(items : Array[LedgerRow]) -> Int32 {
  items.fold(init=0, (n, r) => n + r.count)
}

///|
fn ledgers(v : Volume, volume : Int32) -> Array[Ledger] {
  let tables = []
  let mut heading = ""
  let mut group : Array[LedgerRow] = []
  let mut prior = ""
  let mut context = ""
  let mut offset = 0
  let mut last = 0
  for i, body in v.pages {
    let page = i + 1
    for pos, line in body.split("\n") {
      let s = line.trim_end().to_owned()
      if s.is_blank() {
        continue
      }
      offset += 1
      if offset - last > 10 && !group.is_empty() {
        if group.length() >= 2 {
          tables.push(Ledger::{
            volume,
            rows: group,
            total: None,
            total_line: "",
            total_page: 0,
            context,
          })
        }
        group = []
        heading = ""
      }
      let c = collapse(s)
      let fields = c.split(" ").to_array()
      if fields.length() >= 2 &&
        fields[0].length() <= 3 &&
        fields[0]
        .iter()
        .all(x => "一二三四五六七八九十".contains(x.to_string())) {
        heading = fields[1].to_owned()
      }
      if line_item(s, page, pos + 1, heading) is Some(item) {
        if group.is_empty() {
          context = prior
        }
        group.push(item)
        last = offset
      } else if c.replace_all(old=" ", new="").has_prefix("合计") &&
        !group.is_empty() {
        let number = fields.iter().find_first(f => digits(f.to_owned()))
        let total = match number {
          Some(num) => Some(@string.parse_int(num)) catch { _ => None }
          None => None
        }
        if group.length() >= 2 {
          tables.push(Ledger::{
            volume,
            rows: group,
            total,
            total_line: s,
            total_page: page,
            context,
          })
        }
        group = []
        heading = ""
      }
      prior = prior + c + "\n"
      if prior.length() > 1300 {
        prior = prior[prior.length() - 1300:].to_owned()
      }
    }
  }
  if group.length() >= 2 {
    tables.push(Ledger::{
      volume,
      rows: group,
      total: None,
      total_line: "",
      total_page: 0,
      context,
    })
  }
  tables
}

///|
fn sections(t : Ledger) -> Array[String] {
  let result = []
  for r in t.rows {
    if !result.contains(r.section) {
      result.push(r.section)
    }
  }
  result
}

///|
fn table_summary(t : Ledger, lib : Library, id : Int32) -> Json {
  let v = lib.volumes[t.volume].source
  {
    "id": id,
    "issuer": v.issuer,
    "filing": v.title,
    "date": v.date,
    "groups": sections(t),
    "rows": t.rows.length(),
    "sum": ledger_sum(t.rows),
    "printed": Json(t.total),
    "context": t.context,
  }
}

///|
fn archive_tables(lib : Library) -> Array[Ledger] {
  let tables = []
  for i, v in lib.volumes {
    if v.source.kind == "PDF" {
      tables.append(ledgers(v, i))
    }
  }
  tables.sort_by((a, b) => sections(b).length() - sections(a).length())
  tables
}
