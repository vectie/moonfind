///|
#derive(Debug, Eq, ToJson, FromJson)
struct DossierHit {
  slot : Int32
  name : String
  line : Int32
  context : String
}

///|
#derive(Debug, Eq, ToJson, FromJson)
struct DossierResults {
  hits : Array[DossierHit]
  matching_lines : Int32
  omitted : Int32
  skipped_slots : Array[Int32]
  issue : String
}

///|
// Deliberately literal, not a regular expression. ASCII folding preserves offsets.
fn dossier_search_json(sources : String, query : String, fold : Bool) -> String {
  evidence_result(() => Json(dossier_results(sources, query, fold)))
}

///|
fn dossier_search(view : BriefView) -> DossierResults {
  @json.from_json(
    @json.parse(
      dossier_search_json(
        Json(view.draft.sources).stringify(),
        view.search_query,
        view.search_fold,
      ),
    ),
  ) catch {
    _ =>
      {
        hits: [],
        matching_lines: 0,
        omitted: 0,
        skipped_slots: [],
        issue: "Loaded captures could not be searched.",
      }
  }
}

///|
fn dossier_capture_section(
  text : String,
  line : Int32,
  before : Bool,
) -> String {
  let lines = source_lines(text)
  let i = (line - 1).max(0).min(lines.length())
  (if before { lines[:i] } else { lines[i:] }).to_owned().join("\n")
}

///|
fn dossier_export(view : BriefView) -> String raise {
  guard !view.pending &&
    view.opened is Some(status) &&
    status.state == "prepared" &&
    status.snapshot is Some(snapshot) &&
    snapshot.brief == view.draft &&
    status.brief_id == view.draft.brief_id &&
    snapshot.state == "prepared" &&
    snapshot.contract_id == "moonfind.brief-snapshot.v1" &&
    snapshot.revision_id == status.revision_id &&
    snapshot.sources.length() == view.draft.sources.length() else {
    fail(
      "Save or reopen a complete unchanged revision before exporting search results.",
    )
  }
  for index, source in snapshot.sources {
    guard source.slot == index + 1 &&
      source.name == view.draft.sources[index].name &&
      source.origin == view.draft.sources[index].origin &&
      source.captured_at == view.draft.sources[index].captured_at &&
      source.kind == view.draft.sources[index].kind &&
      source.byte_count * 2 == view.draft.sources[index].content_hex.length() &&
      source.digest.has_prefix("sha256:") else {
      fail("Saved source identity is incomplete; reopen the retained revision.")
    }
  }
  let results = dossier_search(view)
  guard !view.search_query.is_empty() &&
    results.issue.is_empty() &&
    results.skipped_slots.is_empty() else {
    fail("Enter a valid query and resolve unreadable captures before export.")
  }
  (
    {
      "contract_id": "moonfind.dossier-reading-search.v1",
      "brief_id": status.brief_id,
      "revision_id": status.revision_id,
      "sources": Json(snapshot.sources),
      "query": view.search_query,
      "ascii_case_fold": view.search_fold,
      "semantics": "Literal substring; one hit per matching line; CRLF, LF and CR delimit lines; no Unicode normalization or Unicode case folding. Source/line order. First 200 hits; context at most 240 Unicode code points plus ellipses.",
      "results": Json(results),
      "boundary": "Local reading aid only. Digests identify host-retained source bytes; matches do not establish truth, relevance, research completion or approval. Sources are not refreshed.",
    } : Json).stringify(indent=2)
}

///|
fn dossier_download(content : String) -> String {
  web_download(
    web(content),
    "moonfind-dossier-search.json",
    "application/json",
    "Search download failed; results remain available. Try again.",
  )
}

///|
fn dossier_panel(emit : @rabbita.Emit[Msg], view : BriefView) -> @rabbita.Html {
  let results = dossier_search(view)
  div(id="dossier-search", [
    h3("Search loaded source dossier"),
    p(
      "Literal single-line search. Case-sensitive by default; optional ASCII-only case folding. Unicode is exact, without normalization. CRLF, LF and CR each delimit one line. One hit per matching line, in source order; first 200 shown. Context is clipped to 240 Unicode code points. No sources are fetched or refreshed.",
    ),
    field_label(
      "Search captured text",
      text_field(
        view.search_query,
        "Literal text",
        emit.map(value => BriefAction(SearchQuery(value))),
      ),
    ),
    action_button(
      if view.search_fold {
        "ASCII case folding: on"
      } else {
        "ASCII case folding: off"
      },
      emit(BriefAction(SearchFold)),
    ),
    p(
      "\{results.matching_lines} matching lines · \{results.omitted} omitted · skipped unreadable slots: " +
      results.skipped_slots.map(slot => slot.to_string()).join(", "),
    ),
    p(results.issue),
    ul(
      results.hits.map(hit => {
        li([
          action_button(
            "Open source \{hit.slot}: " + hit.name + " · line \{hit.line}",
            emit(BriefAction(SearchOpen(hit.slot, hit.line))),
          ),
          action_button(
            "Select passage from this search hit",
            emit(
              BriefAction(
                PassageMemo(
                  view.passage_memo.key,
                  view.passage_memo.token,
                  FromSearch(hit.slot, hit.line),
                ),
              ),
            ),
          ),
          pre(
            style=["white-space:pre-wrap", "overflow-wrap:anywhere"],
            hit.context,
          ),
        ])
      }),
    ),
    match view.search_open {
      Some((slot, line)) if slot > 0 && slot <= view.draft.sources.length() => {
        let source = view.draft.sources[slot - 1]
        div(id="dossier-open-capture", [
          h3("Source \{slot}: " + source.name + " · opened at line \{line}"),
          p(
            "Capture from the selected line onward. Earlier lines can be expanded below. Display line endings are normalized; retained bytes are unchanged.",
          ),
          pre(
            style=[
              "white-space:pre-wrap", "overflow-wrap:anywhere", "max-height:320px",
              "overflow:auto",
            ],
            dossier_capture_section(
              brief_source_preview(source.content_hex),
              line,
              false,
            ),
          ),
          details([
            summary("Earlier capture lines"),
            pre(
              style=["white-space:pre-wrap", "overflow-wrap:anywhere"],
              dossier_capture_section(
                brief_source_preview(source.content_hex),
                line,
                true,
              ),
            ),
          ]),
        ])
      }
      _ => div("")
    },
    if view.opened.map(status => status.state == "prepared").unwrap_or(false) &&
      !view.pending {
      action_button(
        "Download search reading artifact",
        emit(BriefAction(SearchExport)),
      )
    } else {
      p(
        "Save or reopen a complete unchanged revision to export digest-bound search results.",
      )
    },
  ])
}
