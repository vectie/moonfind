///|
#derive(Debug, Eq, ToJson, FromJson)
struct TranscriptCorrection {
  number : Int32
  text : String
}

///|
#derive(Debug, Eq)
struct TranscriptRevision {
  editing : Int32
  text : String
  corrections : Array[TranscriptCorrection]
}

///|
enum TranscriptRevisionMsg {
  Begin(Int32)
  Write(String)
  Apply
  Cancel
  Restore(Int32)
  Discard
  Download
  Retain
}

///|
fn empty_transcript_revision() -> TranscriptRevision {
  { editing: 0, text: "", corrections: [], }
}

///|
fn transcript_corrected_text(state : TranscriptView, number : Int32) -> String {
  for correction in state.revision.corrections {
    if correction.number == number {
      return correction.text
    }
  }
  state.capture
  .bind(capture => capture.cues.get(number - 1))
  .map(cue => cue.text)
  .unwrap_or("")
}

///|
fn transcript_editor_dirty(state : TranscriptView) -> Bool {
  state.revision.editing > 0 &&
  state.revision.text !=
  transcript_corrected_text(state, state.revision.editing)
}

///|
fn transcript_revision_pending(state : TranscriptView) -> Bool {
  !state.revision.corrections.is_empty() || transcript_editor_dirty(state)
}

///|
fn transcript_correction_text(text : String) -> String {
  text.replace_all(old="\r\n", new="\n").replace_all(old="\r", new="\n")
}

///|
// Replace only selected cue payload spans. Everything outside those spans keeps
// its original UTF-8 bytes, including BOM, mixed delimiters and non-cue blocks.
fn transcript_splice_corrections(
  hex : String,
  capture_json : String,
  corrections_json : String,
) -> String {
  evidence_result(() => {
    Json::object({
      "hex": transcript_corrected_bytes(hex, capture_json, corrections_json),
    })
  })
}

///|
fn transcript_revision_source(view : BriefView) -> BriefInputSource raise {
  let state = view.transcript
  guard state.source is Some(source) &&
    state.capture is Some(capture) &&
    view.draft.sources.get(state.slot - 1) == Some(source) else {
    fail("Open a current transcript before preparing a revised copy.")
  }
  guard !state.revision.corrections.is_empty() else {
    fail(
      "Apply at least one changed cue before preparing a revised transcript.",
    )
  }
  guard !transcript_editor_dirty(state) else {
    fail(
      "Apply or cancel the current cue edit before preparing a revised transcript.",
    )
  }
  let hex = match
    @json.parse(
      transcript_splice_corrections(
        source.content_hex,
        ToJson::to_json(capture).stringify(),
        Json(state.revision.corrections).stringify(),
      ),
    ) {
    { "hex": String(hex), .. } => hex
    { "error": String(message), .. } => fail(message)
    _ => fail("The revised transcript could not be prepared.")
  }
  let revised = {
    name: "moonfind-revised-transcript." +
    (if capture.format == "subrip" { "srt" } else { "vtt" }) +
    ".txt",
    origin: "User-edited transcript working copy from source slot \{state.slot}: " +
    source.name +
    "; original capture time: " +
    source.captured_at +
    "; original origin: " +
    source.origin +
    "; \{state.revision.corrections.length()} cue text corrections; timings unchanged; speech not verified",
    captured_at: brief_now(),
    kind: "pasted-text",
    content_hex: hex,
  }
  let parsed = transcript_capture(revised)
  guard parsed.format == capture.format &&
    parsed.cues.length() == capture.cues.length() &&
    parsed.ignored_blocks == capture.ignored_blocks else {
    fail("Corrections must preserve transcript structure.")
  }
  for i, cue in parsed.cues {
    let original = capture.cues[i]
    guard cue.number == original.number &&
      cue.identifier == original.identifier &&
      cue.timing == original.timing &&
      cue.start_ms == original.start_ms &&
      cue.end_ms == original.end_ms &&
      cue.text == transcript_corrected_text(state, cue.number) else {
      fail("Corrections must preserve cue identity and timestamps.")
    }
  }
  revised
}

///|
fn transcript_revision_download(hex : String, format : String) -> String {
  let subrip = format == "subrip"
  let bytes = @hex.decode(hex) catch {
    _ =>
      return "Revised transcript download failed; corrections remain. Try again."
  }
  web_download(
    web(bytes),
    "moonfind-revised-transcript." + (if subrip { "srt" } else { "vtt" }),
    if subrip {
      "application/x-subrip"
    } else {
      "text/vtt"
    },
    "Revised transcript download failed; corrections remain. Try again.",
  )
}

///|
fn update_transcript_revision(
  action : TranscriptRevisionMsg,
  view : BriefView,
) -> BriefView raise {
  let state = view.transcript
  let edit = state.revision
  match action {
    Begin(number) => {
      guard state.capture is Some(capture) &&
        capture.cues.get(number - 1) is Some(_) else {
        fail("Choose a current cue to correct.")
      }
      guard !transcript_editor_dirty(state) else {
        fail("Apply or cancel the current cue edit before editing another cue.")
      }
      {
        ..view,
        transcript: {
          ..state,
          revision: {
            ..edit,
            editing: number,
            text: transcript_corrected_text(state, number),
          },
        },
        error: None,
      }
    }
    Write(text) => {
      guard edit.editing > 0 else { return view }
      {
        ..view,
        transcript: { ..state, revision: { ..edit, text, }, },
        error: None,
      }
    }
    Apply => {
      guard state.capture is Some(capture) &&
        capture.cues.get(edit.editing - 1) is Some(cue) else {
        fail("Choose a current cue to correct.")
      }
      let text = transcript_correction_text(edit.text)
      let corrections = edit.corrections.filter(correction => {
        correction.number != cue.number
      })
      if text != cue.text {
        corrections.push({ number: cue.number, text, })
      }
      let candidate = {
        ..view,
        transcript: {
          ..state,
          revision: { editing: 0, text: "", corrections, },
        },
        error: None,
      }
      if !corrections.is_empty() {
        ignore(transcript_revision_source(candidate))
      }
      candidate
    }
    Cancel =>
      {
        ..view,
        transcript: { ..state, revision: { ..edit, editing: 0, text: "", }, },
        error: None,
      }
    Restore(number) => {
      guard !transcript_editor_dirty(state) else {
        fail("Cancel or apply the current cue edit before restoring a cue.")
      }
      {
        ..view,
        transcript: {
          ..state,
          revision: {
            editing: 0,
            text: "",
            corrections: edit.corrections.filter(correction => {
              correction.number != number
            }),
          },
        },
        error: None,
      }
    }
    Discard =>
      {
        ..view,
        transcript: { ..state, revision: empty_transcript_revision(), },
        error: None,
      }
    Download => {
      let source = transcript_revision_source(view)
      let error = transcript_revision_download(
        source.content_hex,
        state.capture.unwrap().format,
      )
      { ..view, error: if error.is_empty() { None } else { Some(error) }, }
    }
    Retain => {
      let source = transcript_revision_source(view)
      guard source.origin.length() <= 2000 else {
        fail(
          "Revised source attribution exceeds the 2,000-character brief limit. Download the revised file separately; original attribution and corrections remain here.",
        )
      }
      guard view.draft.sources.length() < 8 &&
        view.draft.sources.fold(init=source.content_hex.length(), (total, item) => {
          total + item.content_hex.length()
        }) <=
        262144 else {
        fail(
          "Revised transcript needs one available source slot and must fit the 128 KiB dossier. Download the revised file or free space first.",
        )
      }
      let capture = transcript_capture(source)
      {
        ..brief_edited(view, {
          ..view.draft,
          sources: view.draft.sources + [source],
        }),
        transcript: {
          ..state,
          slot: view.draft.sources.length() + 1,
          source: Some(source),
          capture: Some(capture),
          revision: empty_transcript_revision(),
        },
      }
    }
  }
}
