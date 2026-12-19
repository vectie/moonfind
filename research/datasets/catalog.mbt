///|
/// A named, versioned read interface. The URL prefix is a provenance
/// restriction, never a destination for caller-controlled network requests.
#derive(ToJson, FromJson)
pub(all) struct Feed {
  name : String
  revision : String
  prefix : String
  kind : String
}

///|
#derive(ToJson, FromJson)
pub(all) struct Row {
  id : String
  kind : String
  title : String
  published_on : String
  source_id : String
  url : String
  excerpt : String
  sha256 : String
}

///|
#derive(ToJson, FromJson)
pub(all) struct Dataset {
  contract : String
  name : String
  scope : String
  as_of : String
  feeds : Array[Feed]
  records : Array[Row]
}

///|
fn valid_date(s : String) -> Bool {
  guard s.length() == 10 && s[4] == 45 && s[7] == 45 else { return false }
  let digits = s.replace_all(old="-", new="")
  guard digits.length() == 8 && digits.iter().all(c => c is ('0'..<='9')) else {
    return false
  }
  let y = @string.parse_int(s[:4]) catch { _ => return false }
  let m = @string.parse_int(s[5:7]) catch { _ => return false }
  let d = @string.parse_int(s[8:]) catch { _ => return false }
  let feb = if y % 4 == 0 && (y % 100 != 0 || y % 400 == 0) { 29 } else { 28 }
  y > 0 &&
  m >= 1 &&
  m <= 12 &&
  d >= 1 &&
  d <= [31, feb, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][m - 1]
}

///|
fn digest(s : String) -> String {
  @crypto.bytes_to_hex_string(@crypto.sha256(@utf8.encode(s)))
}

///|
fn is_digest(s : String) -> Bool {
  s.length() == 64 && s.iter().all(c => c is ('a'..<='f' | '0'..<='9'))
}

///|
fn Feed::valid(f : Feed) -> Bool {
  guard f.prefix.strip_prefix("https://") is Some(rest) &&
    rest.find("/") is Some(end) else {
    return false
  }
  key(f.name) &&
  key(f.revision) &&
  key(f.kind) &&
  end > 0 &&
  f.prefix.has_suffix("/") &&
  rest[:end].iter().all(c => c is ('a'..<='z' | '0'..<='9' | '-' | '.')) &&
  !["..", "?", "#", "@", "%", "\\", " "].any(t => f.prefix.contains(t))
}

///|
fn Feed::admits(f : Feed, url : String) -> Bool {
  url.has_prefix(f.prefix) &&
  url.length() > f.prefix.length() &&
  url.length() <= 1000 &&
  !url.contains("..") &&
  url[f.prefix.length():]
  .iter()
  .all(c => c is ('a'..<='z' | 'A'..<='Z' | '0'..<='9' | '/' | '-' | '_' | '.'))
}

///|
fn key(s : String) -> Bool {
  s.length() is (1..<=100) &&
  s
  .iter()
  .all(c => c is ('a'..<='z' | 'A'..<='Z' | '0'..<='9' | '-' | '.' | '_'))
}

///|
/// Revalidate the complete snapshot before returning its immutable identity.
/// A scope is a caller-verified jurisdiction or collection, never inferred
/// from a title. Records are excerpts with a digest of the underlying page.
/// ```moonbit nocheck
/// fn identity(d : @datasets.Dataset) -> String raise {
///   d.version()
/// }
/// ```
pub fn Dataset::version(self : Dataset) -> String raise {
  guard self.contract == "moonfind.dataset.v1" &&
    key(self.name) &&
    key(self.scope) &&
    valid_date(self.as_of) &&
    self.feeds.length() is (1..<=32) &&
    self.records.length() <= 2000 else {
    fail("Invalid dataset header")
  }
  let feeds : Map[String, Feed] = Map([])
  let names = Set([])
  for f in self.feeds {
    guard f.valid() && !feeds.contains(f.kind) && !names.contains(f.name) else {
      fail("Ambiguous or invalid interface")
    }
    names.insert(f.name)
    feeds[f.kind] = f
  }
  let ids = Set([])
  let urls = Set([])
  for r in self.records {
    guard feeds.get(r.kind) is Some(f) &&
      key(r.id) &&
      !ids.contains(r.id) &&
      !urls.contains(r.url) &&
      valid_date(r.published_on) &&
      r.published_on <= self.as_of &&
      is_digest(r.sha256) &&
      f.admits(r.url) &&
      r.title.trim().length() is (1..<=512) &&
      r.excerpt.trim().length() is (1..<=4096) &&
      r.source_id.length() <= 128 else {
      fail("Invalid or repeated dataset record")
    }
    ids.insert(r.id)
    urls.insert(r.url)
  }
  digest(ToJson::to_json(self).stringify())
}

///|
/// Describe the reusable interfaces without disclosing record text.
/// ```moonbit nocheck
/// fn describe(d : @datasets.Dataset) -> Json raise {
///   d.catalog()
/// }
/// ```
pub fn Dataset::catalog(self : Dataset) -> Json raise {
  let interfaces : Array[Json] = self.feeds.map(f => {
    "interface": f,
    "rows": self.records.filter(r => r.kind == f.kind).length(),
  })
  {
    "contract": "moonfind.catalog.v1",
    "dataset": self.name,
    "scope": self.scope,
    "as_of": self.as_of,
    "version": self.version(),
    "interfaces": interfaces,
    "methods": if self.feeds
      .iter()
      .all(f => f.kind is ("supplier_award" | "reviewed_award")) {
      ["lookup", "search", "suppliers"]
    } else {
      ["lookup", "search"]
    },
    "read_only": true,
  }
}
