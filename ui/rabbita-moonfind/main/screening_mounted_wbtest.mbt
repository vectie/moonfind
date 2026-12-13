///|
// Minimal controlled DOM for Rabbita mount/diff and actual event handlers.
// This does not emulate layout, a browser engine, file picking or native I/O.
fn screening_dom_install() -> Unit {
  screen_events.clear()
  mounted_fixture.val = Some(
    browser_fixture(
      test_dom_loader(test_dom_package_path()),
      "screening-test-root",
    ),
  )
}

///|
fn screening_dom_flush() -> Unit {
  fixture_command_flush()
}

///|
fn screening_dom_event(
  tag : String,
  text : String,
  index : Int32,
  kind : String,
  value : String,
) -> Unit {
  let env = mounted_fixture.val.unwrap()
  let nodes = web_list(web_call(env.root, "querySelectorAll", [web(tag)])).filter(n => {
      text.is_empty() ||
      web_attr(n, "textContent") == text ||
      web_attr(n, "ariaLabel") == text
    },
  )
  guard nodes.get(index) is Some(node) else {
    abort("Missing mounted " + tag + " " + text)
  }
  node.set_with_string("value", value)
  screen_events.push({
    "tag": tag,
    "text": text,
    "index": index,
    "kind": kind,
    "value": value,
  })
  let event : @js.Value = env.win.new_with_string(
    if kind == "click" {
      "MouseEvent"
    } else if kind == "input" {
      "InputEvent"
    } else {
      "Event"
    },
    [web(kind), try! @js.Value::from_json({ "bubbles": true })],
  )
  ignore(web_call(node, "dispatchEvent", [event]))
}

///|
fn screening_dom_text() -> String {
  web_attr(mounted_fixture.val.unwrap().root, "textContent")
}

///|
fn screening_dom_events() -> String {
  Json(screen_events).stringify(indent=2)
}

///|
fn screening_dom_restore() -> Unit {
  mounted_fixture.val.unwrap().close()
  mounted_fixture.val = None
}

///|
async test "screening mounted DOM handlers screen revise save New reopen and reimport without retargeting" {
  find_test_async(() => {
    install_choice_storage("ok")
    defer restore_choice_storage()
    let base = reading_fixture()
    screening_dom_install()
    defer screening_dom_restore()
    let observed = Ref(base)
    let retained = Ref(base.draft)
    let cell = test_state_component(
      model=base,
      update=(emit, message, view) => {
        guard message is BriefAction(action) else {
          return (@rabbita.none, view)
        }
        let (_, reduced) = update_brief_view(emit, action, view)
        // Controlled successful host responses exercise production Save/Open/Loaded
        // handlers. No HTTP command is executed and native retention is not claimed.
        let next = match action {
          Save => {
            retained.val = view.draft
            let opened = update_brief_view(
                emit,
                Loaded(
                  reduced.generation,
                  view.draft.brief_id,
                  "",
                  Ok(notes_payload(view.draft)),
                ),
                reduced,
              ).1
            {
              ..opened,
              catalog: [
                {
                  brief_id: view.draft.brief_id,
                  revision_id: "notes-revision",
                  question: view.draft.question,
                  state: "prepared",
                },
              ],
            }
          }
          Open(id, revision) =>
            update_brief_view(
              emit,
              Loaded(
                reduced.generation,
                id,
                revision,
                Ok(notes_payload(retained.val)),
              ),
              reduced,
            ).1
          // Explicit fixture button appends the exact existing selection capture
          // at a new source slot, like a second local selection import.
          Refresh =>
            sync_screening(
              brief_edited(reduced, {
                ..reduced.draft,
                sources: reduced.draft.sources + [base.draft.sources[1]],
              }),
            )
          _ => reduced
        }
        observed.val = next
        (@rabbita.none, next)
      },
      view=(emit, view) => {
        div([
          screening_panel(emit, view),
          action_button("Save prepared brief", emit(BriefAction(Save))),
          action_button("New blank brief", emit(BriefAction(New))),
          action_button(
            "Reopen saved fixture",
            emit(BriefAction(Open(base.draft.brief_id, "notes-revision"))),
          ),
          action_button("Append selection fixture", emit(BriefAction(Refresh))),
        ])
      },
    )
    @rabbita.new(cell).mount("screening-test-root")
    screening_dom_flush()
    screening_dom_event("button", "Screen citation", 0, "click", "")
    screening_dom_flush()
    screening_dom_event("select", "", 1, "change", "include")
    screening_dom_flush()
    screening_dom_event(
      "textarea", "Screening rationale", 0, "input", "Mounted handler rationale 🌒",
    )
    screening_dom_flush()
    screening_dom_event("button", "Save and next unscreened", 0, "click", "")
    screening_dom_flush()
    assert_eq(observed.val.screening.log.decisions.length(), 1)
    assert_eq(observed.val.screening.editor.unwrap().reference.record_number, 2)
    assert_true(screening_dom_text().contains("include: 1"))
    screening_dom_event("select", "", 1, "change", "exclude")
    screening_dom_flush()
    screening_dom_event(
      "textarea", "Screening rationale", 0, "input", "Independent same-DOI exclusion",
    )
    screening_dom_flush()
    screening_dom_event("button", "Save decision", 0, "click", "")
    screening_dom_flush()
    screening_dom_event("button", "Save prepared brief", 0, "click", "")
    screening_dom_flush()
    let decisions = observed.val.screening.log.decisions
    assert_eq(decisions.length(), 2)
    assert_true(observed.val.opened is Some(_))
    screening_dom_event("button", "New blank brief", 0, "click", "")
    screening_dom_flush()
    assert_true(observed.val.screening.log.decisions.is_empty())
    screening_dom_event("button", "Reopen saved fixture", 0, "click", "")
    screening_dom_flush()
    assert_eq(observed.val.screening.log.decisions, decisions)
    assert_true(screening_dom_text().contains("include: 1"))
    screening_dom_event("button", "Append selection fixture", 0, "click", "")
    screening_dom_flush()
    assert_eq(reference_catalog(observed.val).references.length(), 13)
    assert_eq(
      screening_status(
        observed.val,
        reference_catalog(observed.val).references[9],
      ),
      "unscreened",
    )
    assert_eq(observed.val.screening.log.decisions, decisions)
    screening_dom_event("select", "", 0, "change", "exclude")
    screening_dom_flush()
    assert_eq(screening_matches(observed.val).length(), 1)
    reading_evidence("screening-mounted-events.json", screening_dom_events())
    reading_evidence("screening-mounted-text.txt", screening_dom_text())
    reading_evidence(
      "screening-mounted-history.json",
      screening_json(observed.val),
    )
  })
}
