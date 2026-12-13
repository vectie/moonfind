///|
fn review_install_native_transport() -> Bool {
  install_native_fixture(false)
}

///|
fn review_native_requests() -> String {
  Json(native_transport.requests).stringify()
}

///|
fn review_restore_native_transport() -> Unit {
  @js.globalThis.set_with_string("fetch", native_transport.old)
}

///|
async test "review draft compiled UI actual native completed result resumes without mutation" {
  find_test_async(() => {
    if !review_install_native_transport() {
      return
    }
    defer review_restore_native_transport()
    install_choice_storage("ok")
    defer restore_choice_storage()
    let (cell, dispatch, close_retained_host) = retained_harness(
      initial_model(),
    )
    defer close_retained_host()
    ignore(dispatch(RefreshMoonTownStatus))
    fixture_http_settle()
    assert_true(current_synthesis(cell.val) is Some(_))
    assert_eq(cell.val.review_phase, ReviewIdle)
    let context = review_result_context(cell.val)
    let output = current_synthesis(cell.val).unwrap()
    assert_eq(output.ideas[0].id, "idea-1")
    ignore(dispatch(ToggleResultIdea(context, "idea-1")))
    fixture_http_settle()
    ignore(dispatch(SetReviewOutcome("request_changes")))
    fixture_http_settle()
    ignore(
      dispatch(
        SetReviewMessage("Need matched evidence 月面 🌒\r\n<script>"),
      ),
    )
    fixture_http_settle()
    ignore(
      dispatch(
        SetInformationGapSummary("Native fixture is not scientific validation"),
      ),
    )
    fixture_http_settle()
    let draft = review_draft(cell.val).to_json()
    let saved = review_draft_json(cell.val)
    cell.val = initial_model()
    ignore(dispatch(RefreshMoonTownStatus))
    fixture_http_settle()
    assert_eq(review_result_context(cell.val), context)
    assert_eq(review_draft(cell.val).to_json(), draft)
    assert_true(cell.val.review_prepare_reply is None)
    assert_true(cell.val.review_pending_context is None)
    assert_eq(cell.val.review_phase, ReviewIdle)
    assert_eq(cell.val.review_workflow.unwrap().state, "ready-for-human-review")
    let html = qa_test_render(cell.val)
    assert_true(html.contains("&lt;script&gt;"))
    assert_true(html.contains("Correlated fixture idea"))
    guard @json.parse(review_native_requests()) is Array(requests) else {
      fail("Missing requests")
    }
    assert_true(requests.all(request => request is { "method": "GET", .. }))
    println(
      "MOONFIND_REVIEW_NATIVE=" +
      (
        {
          "context": context,
          "source_digest": cell.val.moontown_result.unwrap().source_digest,
          "selected_ids": review_scope_ids(cell.val.review_scope),
          "saved_draft": saved,
          "requests": requests,
          "html": html,
          "mutation_requests": 0,
          "review_state": cell.val.review_workflow.unwrap().state,
        } : Json).stringify(),
    )
  })
}
