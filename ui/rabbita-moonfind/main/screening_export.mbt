///|
fn screening_export_ready(view : BriefView) -> Unit raise {
  guard !view.pending &&
    !view.screening.blocked &&
    view.screening.log.brief_id == view.draft.brief_id &&
    reference_catalog(view).issues.is_empty() &&
    reference_timeline_problem(view.reference_timeline) is None else {
    fail(
      "Wait for the brief operation and resolve unreadable sources, storage or invalid year filters before exporting screening results.",
    )
  }
}

///|
fn screening_json(view : BriefView) -> String raise {
  screening_export_ready(view)
  let result = (
    {
      "contract_id": "moonfind.screening-report.v1",
      "brief_id": view.draft.brief_id,
      "question": view.draft.question,
      "scope": view.screening.scope,
      "reading_list_filters": {
        "query": view.reference_query,
        "doi_candidates_only": view.reference_duplicates,
        "doi_group": view.reference_doi_filter,
        "publication_years": ToJson::to_json(view.reference_timeline),
      },
      "visible_rows": Json(
        screening_matches(view).map(reference => {
          (
            {
              "reference": ToJson::to_json(reference),
              "status": screening_status(view, reference),
              "latest_decision": Json(screening_latest(view, reference)),
            } : Json)
        }),
      ),
      "history_revision": view.screening.log.revision,
      "complete_history": ToJson::to_json(view.screening.log.decisions),
      "browser_save_verified": view.screening.saved,
      "boundary": "Human-authored citation screening, not scientific acceptance or full-text review. Visible rows respect text/DOI/year and screening-status filters. Complete history includes all decisions, prior revisions and detached captures, including private rationales and full selection-capture bodies. Other brief source bodies are excluded. An unsaved editor is not a confirmed decision and is excluded. This export is inspectable JSON; no automatic restore/import is provided. Native brief Save does not include this browser-local history.",
    } : Json).stringify(indent=2)
  guard brief_text_hex(result).length() <= 8 * 1024 * 1024 else {
    fail(
      "Screening report exceeds 4 MiB; narrow the visible-row filters before exporting.",
    )
  }
  result
}

///|
// Quote every CSV cell and neutralize spreadsheet formula prefixes.
fn screening_csv_cell(value : String) -> String {
  let safe = if web_test(
      value,
      "^[\\s\\u0000-\\u001f\\u007f]*[=+\\-@]",
      flags="u",
    ) {
    "'" + value
  } else {
    value
  }
  "\"" + safe.replace_all(old="\"", new="\"\"") + "\""
}

///|
fn screening_csv(view : BriefView) -> String raise {
  screening_export_ready(view)
  let lines = [
    [
      "brief_id", "source_slot", "source_name", "source_digest", "original_record",
      "title", "authors", "availability", "doi", "screening_status", "rationale",
      "decision_sequence",
    ]
    .map(screening_csv_cell)
    .join(","),
  ]
  for reference in screening_matches(view) {
    let entry = screening_latest(view, reference)
    lines.push(
      [
        view.draft.brief_id,
        reference.source_slot.to_string(),
        reference.source_name,
        reference.source_digest,
        reference.record_number.to_string(),
        reference.title,
        reference.authors.join("; "),
        reference.availability,
        reference.doi,
        screening_status(view, reference),
        entry.map(x => x.rationale).unwrap_or(""),
        entry.map(x => x.sequence.to_string()).unwrap_or(""),
      ]
      .map(screening_csv_cell)
      .join(","),
    )
  }
  let result = lines.join("\r\n") + "\r\n"
  guard brief_text_hex(result).length() <= 4 * 1024 * 1024 else {
    fail("Screening CSV exceeds 2 MiB; narrow the visible-row filters.")
  }
  result
}

///|
fn screening_download(content : String, csv : Bool) -> String {
  web_download(
    web(content),
    if csv {
      "moonfind-screening.csv"
    } else {
      "moonfind-screening-history.json"
    },
    if csv {
      "text/csv"
    } else {
      "application/json"
    },
    "Screening download failed. Decisions remain available; retry before leaving.",
  )
}
