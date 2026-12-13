///|
priv struct FindAsyncFixtureTicket {
  ready : @js.Promise[@js.Value]?
  mut released : Bool
  resolve : @js.Value
}

///|
priv struct FixtureQueue {
  mut tail : @js.Promise[@js.Value]?
  mut registered : Int32
  mut completed : Int32
}

///|
let async_fixture_queue : FixtureQueue = {
  tail: None,
  registered: 0,
  completed: 0,
}

///|
fn find_async_fixture_ticket() -> FindAsyncFixtureTicket {
  let queue = async_fixture_queue
  let ready = queue.tail
  let mut release = web_global("undefined")
  let next : @js.Promise[@js.Value] = @js.globalThis.new_with_string(
    "Promise",
    [(resolve : @js.Value, _reject : @js.Value) => release = resolve],
  )
  queue.tail = Some(next)
  queue.registered += 1
  { ready, released: false, resolve: release, }
}

///|
fn FindAsyncFixtureTicket::ready(
  self : FindAsyncFixtureTicket,
) -> @js.Promise[@js.Value] {
  match self.ready {
    Some(ready) => ready
    None => web_call(web_global("Promise"), "resolve", [web(0)]).cast()
  }
}

///|
fn FindAsyncFixtureTicket::release(self : FindAsyncFixtureTicket) -> Unit {
  if self.released {
    abort("Async fixture released twice")
  }
  self.released = true
  let _ : @js.Value = self.resolve.apply([web(0)])
  let queue = async_fixture_queue
  queue.completed += 1
  if queue.completed == queue.registered {
    let result : Json = {
      "registered": queue.registered,
      "completed": queue.completed,
    }
    println("FIND_ASYNC_TESTS_COMPLETE=" + result.stringify())
    queue.tail = None
    queue.completed = 0
    queue.registered = 0
  }
}

///|
// Keep a browser realm for the entire test process, as in a browser runner.
// Framework continuations can settle after an individual fixture is restored.
fn find_fixture_browser_base(loader : @js.Value) -> Unit {
  if primary_fixture.val is None {
    primary_fixture.val = Some(
      browser_fixture(loader, "moonfind-test", primary=true),
    )
  }
}

///|
// These fixtures own process-global browser doubles. Defer them until the
// synchronous driver finishes, then run each unchanged async body in FIFO order.
// The framework's original async assertion/error handler remains in charge.
async fn find_test_async(op : async () -> Unit) -> Unit {
  find_fixture_browser_base(test_dom_loader(test_dom_package_path()))
  let ticket = find_async_fixture_ticket()
  ignore(ticket.ready().wait())
  defer ticket.release()
  op()
}
