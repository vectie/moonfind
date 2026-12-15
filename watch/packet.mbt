///|
fn has_day(s : String) -> Bool {
  s.length() >= 10 &&
  s[4:5] == "-"[:] &&
  s[7:8] == "-"[:] &&
  (s[:4].to_owned() + s[5:7].to_owned() + s[8:10].to_owned())
  .iter()
  .all(c => c is ('0'..<='9')) &&
  s[5:7] >= "01"[:] &&
  s[5:7] <= "12"[:] &&
  s[8:10] >= "01"[:] &&
  s[8:10] <= "31"[:]
}

///|
/// Only arXiv descriptive metadata, never the article text or search HTML.
/// An old publication with a future revision is not an as-of observation.
fn eligible(h : Hit, before : String) -> Bool {
  h.source == "arxiv" &&
  h.access == "free-paper" &&
  h.url.has_prefix("https://arxiv.org/abs/") &&
  has_day(h.published) &&
  has_day(h.revision) &&
  h.published[:10].to_owned() <= h.revision[:10].to_owned() &&
  h.revision[:10].to_owned() < before &&
  !h.summary.is_blank()
}

///|
pub async fn brief(
  root : String,
  before : String,
  terms : Array[String],
) -> String {
  guard before.length() == 10 && has_day(before) && terms.length() is (1..<=16) else {
    fail("Specify cutoff and topics")
  }
  let cards : Array[Json] = []
  let seen = Set([])
  for topic in terms {
    let state : Snapshot = @json.from_json(
      @json.parse(run("snapshot", root, topic), reject_duplicate_keys=true),
    )
    guard state.schema == "moonfind.watch.v1" && state.query == clean(topic) else {
      fail("Topic mismatch")
    }
    let mut selected = 0
    for h in state.records {
      if selected == 40 {
        break
      }
      guard eligible(h, before) && !seen.contains(h.key) else { continue }
      selected += 1
      seen.insert(h.key)
      cards.push({
        "topic": state.query,
        "record": ToJson::to_json(h),
        "digest": hash(ToJson::to_json(h).stringify()),
      })
    }
  }
  guard !cards.is_empty() else { fail("No time-eligible open papers") }
  let packet : Json = {
    "schema": "moonfind.asof.v1",
    "before": before,
    "cards": cards,
  }
  packet.stringify()
}
