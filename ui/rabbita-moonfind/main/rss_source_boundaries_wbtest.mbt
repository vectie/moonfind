///|
// Only the OS/browser boundary is replaced. The actual production picker and
// decoder run. Promise assertions report failures to the Node test process.
fn rss_test_picker(
  choose : ((String, String, String) -> String, (String) -> Unit) -> Unit,
  capture : (String, String, String) -> String,
  xml : String,
) -> @js.Promise[Unit] {
  @js.Promise::from_async(() => {
    exercise_source_picker(
      done => choose(capture, done),
      ".rss,.xml",
      "selected.rss",
      xml,
    )
  })
}

///|
async test "RSS actual picker handles complete read cancellation duplicates wrong type size and disk failure without fetching" {
  find_test_async(() => {
    rss_test_picker(rss_source_choose, rss_source_capture, rss_test_xml()).wait()
  })
}

///|
fn rss_test_artifact_write(name : String, content : String) -> Unit {
  save_fixture("MOONFIND_RSS_EVIDENCE", name, content)
}

///|
async fn rss_test_blob_verify(expected : String, name : String) -> String {
  verify_download(
    @utf8.encode(expected),
    name,
    "",
    "MOONFIND_RSS_EVIDENCE",
    receipt=name + ".receipt.json",
  )
}

///|
async test "RSS real Blob selected JSON and CSV downloads fail repairably and reopen with exact bytes" {
  find_test_async(() => {
    install_choice_storage("ok")
    defer restore_choice_storage()
    let imported = rss_test_model()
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
    rss_test_artifact_write("rss-original.xml", rss_test_xml())
    rss_test_artifact_write(
      "rss-items.json",
      brief_source_preview(model.brief.draft.sources[1].content_hex),
    )
    rss_test_artifact_write("rss-explorer.html", qa_test_render(model))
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
            rss_test_blob_verify(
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
