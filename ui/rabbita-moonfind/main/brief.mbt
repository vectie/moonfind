///|
#derive(Debug, Eq, ToJson, FromJson)
struct BriefInputSource {
  name : String
  origin : String
  captured_at : String
  kind : String
  content_hex : String
}

///|
#derive(Debug, Eq, ToJson, FromJson)
struct BriefDraft {
  contract_id : String
  brief_id : String
  parent_revision : String?
  question : String
  objective : String
  audience : String
  decision : String
  source_restrictions : String
  requested_filenames : Array[String]
  acceptance_criteria : String
  sources : Array[BriefInputSource]
}

///|
#derive(Debug, ToJson, FromJson)
struct BriefSource {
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
#derive(Debug, ToJson, FromJson)
struct BriefSnapshot {
  contract_id : String
  revision_id : String
  state : String
  brief : BriefDraft
  sources : Array[BriefSource]
  boundary : String
}

///|
#derive(Debug, FromJson)
struct BriefStatus {
  contract_id : String
  brief_id : String
  revision_id : String
  state : String
  snapshot : BriefSnapshot?
  issues : Array[String]
}

///|
#derive(Debug, FromJson)
struct BriefListItem {
  brief_id : String
  revision_id : String
  question : String
  state : String
}

///|
struct BriefView {
  screening : ScreeningState
  screening_sessions : Map[String, ScreeningState]
  passage_memo : PassageMemoState
  passage_memo_sessions : Map[String, PassageMemoState]
  transcript : TranscriptView
  json_evidence : JsonEvidenceView
  reading_notes : ReadingNotesState
  reading_note_sessions : Map[String, ReadingNotesState]
  reference_shortlist : Array[ReferenceChoice]
  reference_source_generation : Int32
  reference_query : String
  reference_duplicates : Bool
  reference_doi_filter : String
  reference_timeline : ReferenceTimeline
  search_query : String
  search_fold : Bool
  search_open : (Int32, Int32)?
  ris : RisView
  endnote : EndnoteView
  nbib : NbibView
  bibtex : BibtexView
  csl : CslView
  csv_join : CsvJoinView
  csv : CsvView
  draft : BriefDraft
  generation : Int32
  pending : Bool
  catalog : Array[BriefListItem]
  opened : BriefStatus?
  error : String?
  storage_problem : String?
  restored_draft : Bool
  paste_name : String
  paste_origin : String
  paste_text : String
}

///|
enum BriefMsg {
  Screening(String, Int32, ScreeningMsg)
  PassageMemo(String, String, PassageMemoMsg)
  Transcript(TranscriptMsg)
  JsonEvidence(JsonEvidenceMsg)
  ReadingNotes(String, Int32, ReadingNotesMsg)
  ReferenceList(ReferenceListMsg)
  SearchQuery(String)
  SearchFold
  SearchOpen(Int32, Int32)
  SearchExport
  Ris(RisMsg)
  Endnote(EndnoteMsg)
  Nbib(NbibMsg)
  Bibtex(BibtexMsg)
  Csl(CslMsg)
  CsvJoin(CsvJoinMsg)
  Csv(CsvMsg)
  New
  Edit(String, String)
  PasteField(String, String)
  AddPaste
  ChooseFiles
  ChooseEmail
  ChooseSlackExport
  ChooseRss
  RssLoaded(Int32, String)
  ChooseAtom
  AtomLoaded(Int32, String)
  ChooseBookmarks
  BookmarksLoaded(Int32, String)
  FilesLoaded(Int32, String)
  RemoveSource(Int32)
  Save
  Open(String, String)
  Loaded(Int32, String, String, Result[Json, Error])
  Refresh
  Listed(Int32, Result[Json, Error])
}

///|
fn brief_new_id() -> String {
  let crypto = web_global("crypto")
  if web_defined(crypto) && web_defined(crypto.get_with_string("randomUUID")) {
    return "brief-" + web_call(crypto, "randomUUID", []).to_string()
  }
  fn digits(obj : String, key : String) {
    web_call(web_call(web_global(obj), key, []), "toString", [web(36)]).to_string()
  }
  let random = digits("Math", "random")
  "brief-" +
  digits("Date", "now") +
  "-" +
  random[random.length().min(2):].to_owned()
}

///|
fn brief_now() -> String {
  web_call(
    @js.globalThis.new_with_string("Date", FixedArray::make(0, web(""))),
    "toISOString",
    [],
  ).to_string()
}

///|
fn browser_brief_mode() -> Bool {
  web_location("pathname") == "/apps/moonfind/briefs"
}

///|
fn brief_source_preview(hex : String) -> String {
  @utf8.decode(@hex.decode(hex)) catch {
    _ => "Unsupported source encoding; save will reject these bytes"
  }
}

///|
fn brief_text_hex(text : String) -> String {
  @hex.encode(@utf8.encode(text))
}

///|
fn brief_choose_files(
  done : (String) -> Unit,
  accept : String,
  multiple : Bool,
) -> Unit {
  local_picker(accept, Sources, done, multiple~)
}

///|
fn blank_brief() -> BriefDraft {
  {
    contract_id: "moonfind.research-brief.v1",
    brief_id: brief_new_id(),
    parent_revision: None,
    question: "",
    objective: "",
    audience: "",
    decision: "",
    source_restrictions: "Use only the selected local captures. No remote fetching.",
    requested_filenames: ["research-report.md"],
    acceptance_criteria: "",
    sources: [],
  }
}

///|
fn initial_brief_view() -> BriefView {
  let (restored, storage_problem) : (BriefDraft?, String?) = try {
    match @json.parse(choice_storage_read("moonfind.offline-brief.v1")) {
      { "value": String(value), .. } => {
        let draft : BriefDraft = @json.from_json(@json.parse(value))
        guard draft.contract_id == "moonfind.research-brief.v1" &&
          !draft.brief_id.is_blank() else {
          fail("Unsupported stored brief")
        }
        (Some(draft), None)
      }
      { "missing": True, .. } => (None, None)
      { "error": String(message), .. } => fail(message)
      _ => fail("Unknown browser storage response")
    }
  } catch {
    error =>
      (
        None,
        Some(
          "The previous browser draft could not be read and has not been replaced. Recover it or use New blank brief explicitly before replacing its browser copy. Details: \{error}",
        ),
      )
  }
  let draft = restored.unwrap_or_else(blank_brief)
  sync_screening(
    sync_reading_notes({
      screening: restore_screening(draft),
      screening_sessions: Map([]),
      passage_memo: restore_passage_memo(draft),
      passage_memo_sessions: Map([]),
      reading_notes: restore_reading_notes(draft),
      reading_note_sessions: {},
      ris: empty_ris_view(),
      endnote: empty_endnote_view(),
      nbib: empty_nbib_view(),
      reference_shortlist: [],
      reference_source_generation: 0,
      reference_query: "",
      reference_duplicates: false,
      reference_doi_filter: "",
      reference_timeline: initial_reference_timeline(),
      search_query: "",
      search_fold: false,
      search_open: None,
      bibtex: empty_bibtex_view(),
      csl: empty_csl_view(),
      csv: empty_csv_view(),
      csv_join: empty_csv_join(),
      json_evidence: empty_json_evidence_view(),
      transcript: empty_transcript_view(),
      draft,
      generation: 0,
      pending: false,
      catalog: [],
      opened: None,
      error: None,
      storage_problem,
      restored_draft: restored is Some(_),
      paste_name: "notes.txt",
      paste_origin: "",
      paste_text: "",
    }),
  )
}

///|
fn brief_reply_error(payload : Json) -> String? {
  match payload {
    { "error": { "message": String(message), .. }, .. } => Some(message)
    _ => None
  }
}

///|
fn brief_catalog_command(
  emit : @rabbita.Emit[Msg],
  generation : Int32,
) -> @rabbita.Cmd {
  @http.get(product_api_url("/api/v1/briefs")).expect_json(
    emit.map(result => BriefAction(Listed(generation, result))),
  )
}

///|
fn brief_edited(view : BriefView, draft : BriefDraft) -> BriefView {
  let parent = match view.opened {
    Some(status) if status.state == "prepared" => Some(status.revision_id)
    _ => draft.parent_revision
  }
  {
    ..view,
    draft: { ..draft, parent_revision: parent, },
    opened: None,
    generation: view.generation + 1,
    reference_source_generation: if reference_sources_appended(
        view.draft.sources,
        draft.sources,
      ) {
      view.reference_source_generation
    } else {
      view.reference_source_generation + 1
    },
    search_open: None,
    error: None,
  }
}

///|
fn update_brief(
  emit : @rabbita.Emit[Msg],
  action : BriefMsg,
  model : Model,
) -> (@rabbita.Cmd, Model) {
  let (command, view) = update_brief_view(emit, action, model.brief)
  let error = if view.draft != model.brief.draft && view.storage_problem is None {
    let failure = choice_storage_write(
      "moonfind.offline-brief.v1",
      Json(view.draft).stringify(),
    )
    if failure.is_blank() {
      view.error
    } else {
      Some(
        "Browser draft retention failed. Keep this page open until the native host confirms save: " +
        failure,
      )
    }
  } else {
    view.error
  }
  (command, { ..model, brief: { ..view, error, }, })
}

///|
fn reduce_brief_view(
  emit : @rabbita.Emit[Msg],
  action : BriefMsg,
  view : BriefView,
) -> (@rabbita.Cmd, BriefView) {
  match action {
    PassageMemo(key, token, action) =>
      update_passage_memo(key, token, action, view)
    Screening(key, revision, action) =>
      update_screening(key, revision, action, view)
    ReadingNotes(key, revision, action) =>
      update_reading_notes(emit, key, revision, action, view)
    ReferenceList(action) => update_reference_list(action, view)
    SearchQuery(query) =>
      (@rabbita.none, { ..view, search_query: query, search_open: None, })
    SearchFold =>
      (
        @rabbita.none,
        { ..view, search_fold: !view.search_fold, search_open: None, },
      )
    SearchOpen(slot, line) => {
      let results = dossier_search(view)
      (
        @rabbita.none,
        {
          ..view,
          search_open: if results.hits.any(hit => {
              hit.slot == slot && hit.line == line
            }) {
            Some((slot, line))
          } else {
            None
          },
        },
      )
    }
    SearchExport => {
      let result = dossier_download(dossier_export(view)) catch {
        error => "\{error}"
      }
      (
        @rabbita.none,
        { ..view, error: if result.is_empty() { None } else { Some(result) }, },
      )
    }
    Ris(action) => update_ris_view(emit, action, view)
    Endnote(action) => update_endnote_view(emit, action, view)
    Nbib(action) => update_nbib_view(emit, action, view)
    Bibtex(action) => update_bibtex_view(emit, action, view)
    Csl(action) => update_csl_view(emit, action, view)
    CsvJoin(action) => update_csv_join(emit, action, view)
    Csv(action) => update_csv_view(emit, action, view)
    JsonEvidence(action) => update_json_evidence(emit, action, view)
    Transcript(action) => update_transcript(emit, action, view)
    New =>
      (
        @rabbita.none,
        {
          ..view,
          ris: empty_ris_view(),
          endnote: empty_endnote_view(),
          nbib: empty_nbib_view(),
          bibtex: empty_bibtex_view(),
          csl: empty_csl_view(),
          csv: empty_csv_view(),
          csv_join: empty_csv_join(),
          json_evidence: empty_json_evidence_view(),
          transcript: empty_transcript_view(),
          draft: blank_brief(),
          reference_shortlist: [],
          reference_source_generation: view.reference_source_generation + 1,
          reference_query: "",
          reference_duplicates: false,
          reference_doi_filter: "",
          reference_timeline: initial_reference_timeline(),
          search_query: "",
          search_open: None,
          generation: view.generation + 1,
          pending: false,
          opened: None,
          error: None,
          storage_problem: None,
          restored_draft: false,
          paste_text: "",
        },
      )
    Edit(_, _)
    | AddPaste
    | ChooseFiles
    | ChooseEmail
    | ChooseSlackExport
    | ChooseRss
    | ChooseAtom
    | ChooseBookmarks
    | RemoveSource(_)
    | Save
    | Open(_, _) if view.pending => (@rabbita.none, view)
    Edit(field, value) => {
      let d = view.draft
      let draft = match field {
        "question" => { ..d, question: value, }
        "objective" => { ..d, objective: value, }
        "audience" => { ..d, audience: value, }
        "decision" => { ..d, decision: value, }
        "restrictions" => { ..d, source_restrictions: value, }
        "filenames" =>
          {
            ..d,
            requested_filenames: value
            .split("\n")
            .map(StringView::to_owned)
            .collect(),
          }
        "criteria" => { ..d, acceptance_criteria: value, }
        _ => d
      }
      (@rabbita.none, if draft == d { view } else { brief_edited(view, draft) })
    }
    PasteField(field, value) =>
      (
        @rabbita.none,
        match field {
          "name" => { ..view, paste_name: value, }
          "origin" => { ..view, paste_origin: value, }
          _ => { ..view, paste_text: value, }
        },
      )
    AddPaste => {
      if view.paste_origin.is_blank() ||
        view.paste_text.is_empty() ||
        view.draft.sources.length() >= 8 ||
        brief_text_hex(view.paste_text).length() > 65536 {
        return (
          @rabbita.none,
          {
            ..view,
            error: Some(
              "Record an origin and non-empty pasted text up to 32 KiB; at most 8 sources can be selected",
            ),
          },
        )
      }
      let source : BriefInputSource = {
        name: view.paste_name,
        origin: view.paste_origin,
        captured_at: brief_now(),
        kind: "pasted-text",
        content_hex: brief_text_hex(view.paste_text),
      }
      (
        @rabbita.none,
        {
          ..brief_edited(view, {
            ..view.draft,
            sources: view.draft.sources + [source],
          }),
          paste_text: "",
        },
      )
    }
    ChooseBookmarks => {
      let generation = view.generation + 1
      (
        @cmd.custom_cmd(scheduler => {
          bookmark_source_choose(bookmark_source_capture, raw => {
            scheduler.add(emit(BriefAction(BookmarksLoaded(generation, raw))))
          })
        }),
        { ..view, generation, },
      )
    }
    BookmarksLoaded(generation, _) if generation != view.generation ||
      view.pending => (@rabbita.none, view)
    BookmarksLoaded(_, raw) =>
      (
        @rabbita.none,
        bookmark_source_loaded(view, raw) catch {
          error => { ..view, error: Some("\{error}"), }
        },
      )
    ChooseRss => {
      let generation = view.generation + 1
      (
        @cmd.custom_cmd(scheduler => {
          rss_source_choose(rss_source_capture, raw => {
            scheduler.add(emit(BriefAction(RssLoaded(generation, raw))))
          })
        }),
        { ..view, generation, },
      )
    }
    RssLoaded(generation, _) if generation != view.generation || view.pending =>
      (@rabbita.none, view)
    RssLoaded(_, raw) =>
      (
        @rabbita.none,
        rss_source_loaded(view, raw) catch {
          error => { ..view, error: Some("\{error}"), }
        },
      )
    ChooseAtom => {
      let generation = view.generation + 1
      (
        @cmd.custom_cmd(scheduler => {
          atom_source_choose(atom_source_capture, raw => {
            scheduler.add(emit(BriefAction(AtomLoaded(generation, raw))))
          })
        }),
        { ..view, generation, },
      )
    }
    AtomLoaded(generation, _) if generation != view.generation || view.pending =>
      (@rabbita.none, view)
    AtomLoaded(_, raw) =>
      (
        @rabbita.none,
        atom_source_loaded(view, raw) catch {
          error => { ..view, error: Some("\{error}"), }
        },
      )
    ChooseEmail => {
      let generation = view.generation
      (
        @cmd.custom_cmd(scheduler => {
          email_source_choose(email_source_capture, value => {
            scheduler.add(emit(BriefAction(FilesLoaded(generation, value))))
          })
        }),
        view,
      )
    }
    ChooseSlackExport => {
      let generation = view.generation
      (
        @cmd.custom_cmd(scheduler => {
          slack_source_choose(slack_source_capture, value => {
            scheduler.add(emit(BriefAction(FilesLoaded(generation, value))))
          })
        }),
        view,
      )
    }
    ChooseFiles => {
      let generation = view.generation
      (
        @cmd.custom_cmd(scheduler => {
          brief_choose_files(
            value => {
              scheduler.add(emit(BriefAction(FilesLoaded(generation, value))))
            },
            ".txt,.md,.csv,.json,.bib,.ris,.enw,.nbib",
            true,
          )
        }),
        view,
      )
    }
    FilesLoaded(generation, _) if generation != view.generation || view.pending =>
      (@rabbita.none, view)
    FilesLoaded(_, raw) =>
      try {
        let payload = @json.parse(raw)
        if payload is { "error": String(error), .. } {
          return (@rabbita.none, { ..view, error: Some(error), })
        }
        guard payload is { "sources": sources, .. } else {
          fail("Invalid local source capture")
        }
        let sources : Array[BriefInputSource] = @json.from_json(sources)
        guard view.draft.sources.length() + sources.length() <= 8 else {
          fail("At most 8 sources can be selected")
        }
        let combined = view.draft.sources + sources
        guard combined.fold(init=0, (total, source) => {
            total + source.content_hex.length()
          }) <=
          262144 else {
          fail("The selected source dossier is limited to 128 KiB total")
        }
        (
          @rabbita.none,
          if sources.is_empty() {
            view
          } else {
            brief_edited(view, {
              ..view.draft,
              sources: view.draft.sources + sources,
            })
          },
        )
      } catch {
        error => (@rabbita.none, { ..view, error: Some("\{error}"), })
      }
    RemoveSource(index) => {
      let sources : Array[BriefInputSource] = []
      for i, source in view.draft.sources {
        if i != index {
          sources.push(source)
        }
      }
      (@rabbita.none, brief_edited(view, { ..view.draft, sources, }))
    }
    Save if view.opened.map(s => s.state == "prepared").unwrap_or(false) =>
      (@rabbita.none, view)
    Save => {
      let generation = view.generation + 1
      (
        @http.post(product_api_url("/api/v1/briefs"))
        .with_json(Json(view.draft))
        .expect_json(
          emit.map(result => {
            BriefAction(Loaded(generation, view.draft.brief_id, "", result))
          }),
        ),
        { ..view, generation, pending: true, error: None, opened: None, },
      )
    }
    Open(id, revision) => {
      let generation = view.generation + 1
      (
        @http.get(product_api_url("/api/v1/briefs/" + id + "/" + revision)).expect_json(
          emit.map(result => {
            BriefAction(Loaded(generation, id, revision, result))
          }),
        ),
        { ..view, generation, pending: true, opened: None, error: None, },
      )
    }
    Loaded(generation, _, _, _) if generation != view.generation ||
      !view.pending => (@rabbita.none, view)
    Loaded(_, _, _, Err(error)) =>
      (
        @rabbita.none,
        {
          ..view,
          pending: false,
          error: Some(
            "Save/reopen was not confirmed. Retry the unchanged draft safely: \{error}",
          ),
        },
      )
    Loaded(_, id, revision, Ok(payload)) =>
      try {
        if brief_reply_error(payload) is Some(error) {
          fail(error)
        }
        let status : BriefStatus = @json.from_json(payload)
        guard status.contract_id == "moonfind.brief-status.v1" &&
          status.brief_id == id &&
          (revision.is_empty() || status.revision_id == revision) &&
          status.state is ("prepared" | "incomplete") else {
          fail("Host returned a different or unsupported brief revision")
        }
        let draft = if status.state == "prepared" {
          guard status.snapshot is Some(snapshot) &&
            snapshot.brief.brief_id == id &&
            snapshot.revision_id == status.revision_id &&
            snapshot.state == "prepared" else {
            fail("Prepared brief snapshot is missing or mismatched")
          }
          if revision.is_empty() && snapshot.brief != view.draft {
            fail("Saved brief does not match the submitted draft")
          }
          snapshot.brief
        } else {
          view.draft
        }
        (
          brief_catalog_command(emit, view.generation),
          {
            ..view,
            draft,
            reference_shortlist: if !revision.is_empty() &&
              status.state == "prepared" {
              []
            } else {
              view.reference_shortlist
            },
            reference_source_generation: if !revision.is_empty() &&
              status.state == "prepared" {
              view.reference_source_generation + 1
            } else {
              view.reference_source_generation
            },
            search_open: None,
            ris: empty_ris_view(),
            endnote: empty_endnote_view(),
            nbib: empty_nbib_view(),
            bibtex: empty_bibtex_view(),
            csl: empty_csl_view(),
            csv: empty_csv_view(),
            csv_join: empty_csv_join(),
            json_evidence: empty_json_evidence_view(),
            transcript: if revision.is_empty() || status.state == "incomplete" {
              view.transcript
            } else {
              empty_transcript_view()
            },
            pending: false,
            opened: Some(status),
            restored_draft: if status.state == "prepared" {
              false
            } else {
              view.restored_draft
            },
            error: if status.issues.is_empty() {
              None
            } else {
              Some(status.issues.join("; "))
            },
          },
        )
      } catch {
        error =>
          (@rabbita.none, { ..view, pending: false, error: Some("\{error}"), })
      }
    Refresh => (brief_catalog_command(emit, view.generation), view)
    Listed(generation, _) if generation != view.generation =>
      (@rabbita.none, view)
    Listed(_, Err(error)) =>
      (
        @rabbita.none,
        { ..view, error: Some("Brief list unavailable: \{error}"), },
      )
    Listed(_, Ok(payload)) =>
      try {
        if brief_reply_error(payload) is Some(error) {
          fail(error)
        }
        let catalog : Array[BriefListItem] = @json.from_json(payload)
        (@rabbita.none, { ..view, catalog, })
      } catch {
        error =>
          (
            @rabbita.none,
            { ..view, error: Some("Brief list unavailable: \{error}"), },
          )
      }
  }
}

///|
fn update_brief_view(
  emit : @rabbita.Emit[Msg],
  action : BriefMsg,
  view : BriefView,
) -> (@rabbita.Cmd, BriefView) {
  let (command, next) = reduce_brief_view(emit, action, view)
  (
    command,
    sync_screening(
      sync_passage_memo(
        sync_reading_notes(sync_json_evidence(sync_transcript(next))),
      ),
    ),
  )
}
