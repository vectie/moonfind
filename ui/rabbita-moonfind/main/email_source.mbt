///|
// Bounded offline MIME reader. No rendering, fetching or sender verification.
fn email_source_capture(
  name : String,
  hex : String,
  captured_at : String,
) -> String {
  evidence_result(() => email_capture(name, hex, captured_at))
}

///|
fn email_source_choose(
  capture : (String, String, String) -> String,
  done : (String) -> Unit,
) -> Unit {
  local_picker(
    ".eml",
    Capture(capture, "Choose one .eml email up to 32 KiB."),
    done,
  )
}
