///|
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct BriefSourceV1 {
  slot : Int32
  name : String
  origin : String
  captured_at : String
  kind : String
  availability : String
  archive_path : String
  byte_count : Int32
  digest : String
}

///|
#derive(Debug, Eq, ToJson, FromJson)
pub(all) struct BriefSnapshotV1 {
  contract_id : String
  revision_id : String
  state : String
  brief : ResearchBriefV1
  sources : Array[BriefSourceV1]
  boundary : String
}

///|
/// Check the spelling of a content-addressed prepared brief revision.
pub fn brief_revision_valid(id : String) -> Bool {
  id.length() == 73 &&
  id.has_prefix("revision-") &&
  brief_hex_valid(id[9:].to_owned())
}

///|
/// Compute the canonical revision ID from the brief fields and retained bytes.
pub fn brief_identity(brief : ResearchBriefV1) -> String {
  "revision-" + brief_digest(@utf8.encode(Json(brief).stringify()))
}

///|
/// Read the exact UTF-8 source bytes, including BOMs and original line endings.
pub fn brief_source_bytes(source : BriefSourceInputV1) -> Bytes raise {
  guard brief_hex_valid(source.content_hex) else {
    fail("Invalid exact source encoding: " + source.name)
  }
  let out = @buffer.Buffer()
  fn digit(code : Int32) -> Int32 {
    if code <= 57 {
      code - 48
    } else {
      code - 87
    }
  }
  for i = 0; i < source.content_hex.length(); i = i + 2 {
    out.write_byte(
      (digit(source.content_hex[i].to_int()) * 16 +
      digit(source.content_hex[i + 1].to_int())).to_byte(),
    )
  }
  let bytes = out.to_bytes()
  let text = @utf8.decode(bytes) catch {
    _ => fail("Unsupported binary or non-UTF-8 source: " + source.name)
  }
  guard @utf8.encode(text) == bytes &&
    text.all(ch => {
      ch == '\n' ||
      ch == '\r' ||
      ch == '\t' ||
      (ch.to_int() >= 32 && ch.to_int() != 127)
    }) else {
    fail("Unsupported binary control bytes: " + source.name)
  }
  bytes
}

///|
/// Build the canonical snapshot used for immutable retention and portable exports.
pub fn brief_snapshot(brief : ResearchBriefV1) -> BriefSnapshotV1 raise {
  let issues = brief_issues(brief)
  guard issues.is_empty() else { fail(issues.join("; ")) }
  let sources : Array[BriefSourceV1] = []
  for i, input in brief.sources {
    let bytes = brief_source_bytes(input)
    let extension = input.name.split(".").last().unwrap().to_owned().to_lower()
    sources.push({
      slot: i + 1,
      name: input.name,
      origin: input.origin,
      captured_at: input.captured_at,
      kind: input.kind,
      availability: "retained-local-capture",
      archive_path: "sources/source-\{i + 1}." + extension,
      byte_count: bytes.length(),
      digest: "sha256:" + brief_digest(bytes),
    })
  }
  {
    contract_id: "moonfind.brief-snapshot.v1",
    revision_id: brief_identity(brief),
    state: "prepared",
    brief,
    sources,
    boundary: brief_boundary(),
  }
}

///|
fn brief_digest(bytes : Bytes) -> String {
  let hex = "0123456789abcdef"
  let digest = StringBuilder()
  for byte in @crypto.sha256(bytes) {
    let value = byte.to_int()
    digest.write_char(hex[value / 16].to_int().unsafe_to_char())
    digest.write_char(hex[value % 16].to_int().unsafe_to_char())
  }
  digest.to_string()
}
