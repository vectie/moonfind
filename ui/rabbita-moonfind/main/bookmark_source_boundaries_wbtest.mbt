///|
// Only file/DOM boundaries are controlled. The production picker and parser
// execute, including their asynchronous file reads and single-completion guard.
fn bookmark_test_picker(
  choose : ((String, String, String) -> String, (String) -> Unit) -> Unit,
  capture : (String, String, String) -> String,
  html : String,
) -> @js.Promise[Unit] {
  @js.Promise::from_async(() => {
    exercise_source_picker(
      done => choose(capture, done),
      ".html,.htm",
      "selected.html",
      html,
    )
  })
}

///|
async test "bookmarks actual picker reads cancels bounds and rejects failures without any URL request" {
  find_test_async(() => {
    bookmark_test_picker(
      bookmark_source_choose,
      bookmark_source_capture,
      bookmark_test_html(),
    ).wait()
  })
}

///|
fn bookmark_test_artifact_write(name : String, content : String) -> Unit {
  save_fixture("MOONFIND_BOOKMARK_EVIDENCE", name, content)
}

///|
async fn bookmark_test_blob_verify(expected : String, name : String) -> String {
  verify_download(
    @utf8.encode(expected),
    name,
    "",
    "MOONFIND_BOOKMARK_EVIDENCE",
    receipt=name + ".receipt.json",
  )
}

///|
async test "bookmarks real Blob selected JSON and CSV files reopen exactly and failed downloads keep the queue" {
  find_test_async(() => {
    install_choice_storage("ok")
    defer restore_choice_storage()
    let imported = bookmark_test_model()
    let searched = update(
        _ => @rabbita.none,
        BriefAction(JsonEvidence(Search("clinic"))),
        imported,
      ).1
    let model = update(
        _ => @rabbita.none,
        BriefAction(JsonEvidence(SelectMatching)),
        searched,
      ).1
    assert_eq(model.brief.json_evidence.selected, [1, 2])
    bookmark_test_artifact_write(
      "research-bookmarks.html.txt",
      bookmark_test_html(),
    )
    bookmark_test_artifact_write(
      "research-bookmarks.json",
      brief_source_preview(model.brief.draft.sources[1].content_hex),
    )
    bookmark_test_artifact_write(
      "bookmark-explorer.html",
      qa_test_render(model),
    )
    for action in [JsonEvidenceMsg::Download, JsonEvidenceMsg::DownloadCsv] {
      for mode in ["create", "click", "ok"] {
        csv_numeric_blob_fixture(mode)
        let result = update(
            _ => @rabbita.none,
            BriefAction(JsonEvidence(action)),
            model,
          ).1
        assert_eq(result.brief.draft, model.brief.draft)
        assert_eq(result.brief.json_evidence, model.brief.json_evidence)
        if mode == "ok" {
          assert_eq(result.brief.error, None)
          assert_eq(
            bookmark_test_blob_verify(
              if action is Download {
                json_evidence_export(model.brief)
              } else {
                json_evidence_csv(model.brief).text
              },
              if action is Download {
                "moonfind-json-evidence-extract.json"
              } else {
                "moonfind-selected-fields.csv"
              },
            ),
            "",
          )
        } else {
          assert_true(result.brief.error.unwrap().contains("download failed"))
        }
        csv_numeric_blob_restore()
      }
    }
  })
}

///|
async test "bookmarks empty queue is explicit and expansion limits leave original dossier unchanged" {
  find_test_async(() => {
    let empty = "<!DOCTYPE NETSCAPE-Bookmark-file-1><DL><p></DL><p>"
    let sources = bookmark_test_sources(html=empty)
    assert_eq(json_evidence_table(sources[1], "/bookmarks").rows.length(), 0)
    let many = StringBuilder()
    many.write_string("<!DOCTYPE NETSCAPE-Bookmark-file-1><DL>")
    for _ in 0..<120 {
      many.write_string("<DT><A HREF='x'>x</A>")
    }
    many.write_string("</DL>")
    let raw = bookmark_test_raw(html=many.to_string())
    assert_true(
      @json.parse(raw) is { "error": String(message), .. } &&
      message.contains("Structured bookmark capture exceeds 32 KiB"),
    )
    let view = initial_brief_view()
    let result = reduce_brief_view(
        _ => @rabbita.none,
        BookmarksLoaded(view.generation, raw),
        view,
      ).1
    assert_eq(result.draft, view.draft)
    assert_eq(result.json_evidence, view.json_evidence)
  })
}
