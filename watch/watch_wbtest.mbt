///|
fn sample_hit() -> Hit {
  {
    key: "arxiv:1234.5678",
    source: "arxiv",
    title: "Title",
    url: "https://arxiv.org/abs/1234.5678v1",
    published: "2022-01-01",
    revision: "2023-01-01",
    access: "free-paper",
    summary: "Abstract",
  }
}

///|
test "deduplicate mirrors and retain direct access and revisions during outages" {
  let a = sample_hit()
  let b = record(
    "datacite", "Title", "https://doi.org/10.48550/arxiv.1234.5678", "2022", "2023",
    "metadata",
  )
  let names = ["arxiv", "datacite"]
  let start = merge("q", [], names, { "arxiv": [a], "datacite": [b] }, 1L)
  assert_eq(start.added.length(), 1)
  let outage = merge("q", start.records, names, { "datacite": [b] }, 2L)
  assert_true(
    outage.changed.is_empty() &&
    outage.added.is_empty() &&
    outage.failed == ["arxiv"],
  )
  assert_eq(outage.records[0].source, "arxiv")
  let later = { ..a, revision: "2024-12-31", }
  let changed = merge("q", outage.records, names, { "arxiv": [later] }, 3L)
  assert_true(changed.changed == [a.key])
  assert_true(eligible(a, "2024-06-01"))
  assert_false(eligible(later, "2024-06-01"))
  assert_false(eligible(b, "2024-06-01"))
}

///|
test "provider limits and formats stay separate" {
  assert_true(
    endpoint("wiki", "日内").has_prefix("https://zh.wikipedia.org/"),
  )
  assert_true(endpoint("news", "a&k=v").contains("a%26k%3Dv"))
  let rss = "<rss><channel><item><title>Example</title><link>https://news.google.com/a</link></item><item><title>Other</title><link>javascript:bad</link></item></channel></rss>"
  let hits = parse("news", rss, false)
  assert_eq(hits.length(), 1)
  assert_eq(hits[0].access, "index-only")
  assert_true((Some(parse("wiki", "{}", false)) catch { _ => None }) is None)
}

///|
test "DeepSeek links are index only and exclude chat content and private URLs" {
  let a = deepseek({
    "results": [
      {
        "title": "来源",
        "url": "https://example.org/a",
        "snippet": "private",
      },
      { "title": "x", "url": "https://user:token@host/" },
    ],
  })
  let b = deepseek({
    "content": [
      { "type": "text", "text": "model answer" },
      {
        "type": "web_search_tool_result",
        "content": [
          {
            "type": "web_search_result",
            "title": "来源",
            "url": "https://example.org/a",
            "encrypted_content": "secret",
          },
        ],
      },
    ],
  })
  assert_true(chinese("ETF日内") && !chinese("intraday"))
  assert_eq(a.length(), 1)
  assert_eq(ToJson::to_json(a), ToJson::to_json(b))
  assert_true(a[0].summary == "" && !eligible(a[0], "2024-06-01"))
  assert_true((Some(deepseek({ "content": [] })) catch { _ => None }) is None)
}

///|
test "UTC timestamps and cutoff use the same date precision" {
  let h = {
    ..sample_hit(),
    published: "2020-05-01T01:00:00Z",
    revision: "2024-05-31T23:59:59Z",
  }
  assert_true(eligible(h, "2024-06-01"))
  assert_false(eligible(h, "2024-05-31"))
}

///|
test "tracked topics refresh recent updates" {
  assert_true(
    endpoint("arxiv", "q-fin:momentum", recent=true).contains(
      "sortBy=lastUpdatedDate",
    ),
  )
  assert_true(
    endpoint("datacite", "volume", recent=true).contains("sort=-updated"),
  )
}

///|
test "reject malformed dates instead of sorting unknowns before the cutoff" {
  let bad = { ..sample_hit(), published: "0000-00-00", revision: "0000-00-00", }
  assert_false(eligible(bad, "2024-06-01"))
  assert_false(has_day("2024-1-001"))
}

///|
test "a Book watch drops unrelated and repeated titles and binds only matched update keys" {
  let list = [
    record(
      "wiki", "债务危机", "https://example.com/a", "", "", "index-only",
    ),
    record(
      "datacite", "ASR model", "https://example.com/b", "", "", "index-only",
    ),
    record(
      "news", "交易规则 除权除息", "https://example.com/c", "", "", "index-only",
    ),
    record(
      "news", "交易规则 除权除息", "https://example.com/d", "", "", "index-only",
    ),
  ]
  let snap : Snapshot = {
    schema: "moonfind.watch.v1",
    query: "交易规则 除权除息 参考价",
    checked: 1L,
    counts: {},
    failed: [],
    records: list,
    added: list.map(r => r.key),
    changed: [list[1].key],
  }
  assert_true(
    book_selection(snap)
    is {
      "records": [{ "title": "交易规则 除权除息", .. }],
      "omitted": 3,
      "added": [_],
      "changed": [],
      ..
    },
  )
  assert_eq(snap.records.length(), 4)
}
