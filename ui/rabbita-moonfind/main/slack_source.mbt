///|
// Local exported evidence only: never contact Slack, resolve users, or open files.
fn slack_source_capture(
  name : String,
  hex : String,
  captured_at : String,
) -> String {
  evidence_result(() => slack_capture(name, hex, captured_at))
}

///|
fn slack_source_choose(
  capture : (String, String, String) -> String,
  done : (String) -> Unit,
) -> Unit {
  local_picker(
    ".json",
    Capture(capture, "Choose one Slack channel-export JSON up to 32 KiB."),
    done,
  )
}
