///|
async fn fixture_http_settle() -> Unit {
  for _ in 0..<20 {
    route_http_tick().wait()
    fixture_command_flush()
  }
}
