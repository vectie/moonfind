///|
fn main {
  let args = @env.args()
  println(@conversion.run_converter(args[2:].to_owned())) catch {
    err => {
      let process : @js.Value = @js.globalThis.get_with_string("process")
      process.set_with_string("exitCode", 1)
      let detail = match err {
        Failure(msg) =>
          match msg.split_once(" FAILED: ") {
            Some((_, reason)) => reason.to_owned()
            None => msg
          }
        _ => err.to_string()
      }
      let stderr : @js.Value = process.get_with_string("stderr")
      let _ : Bool = stderr.apply_with_string("write", [
        "MoonFind: " + detail + "\n",
      ])
    }
  }
}
