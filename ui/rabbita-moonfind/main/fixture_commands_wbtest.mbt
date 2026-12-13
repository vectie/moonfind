///|
// Execute commands through the supported App.mount runtime. Fixtures keep
// their fetch/media mocks; no private framework command representation is used.
fn fixture_command_dom_begin(
  loader : @js.Value,
  mount : (String) -> Unit,
  on_frame : () -> Unit,
) -> () -> Unit {
  let previous = mounted_fixture.val
  let env = browser_fixture(loader, "command-fixture", on_frame~)
  mounted_fixture.val = Some(env)
  mount("command-fixture")
  env.flush()
  () => {
    env.close()
    mounted_fixture.val = previous
  }
}

///|
fn fixture_command_flush() -> Unit {
  mounted_fixture.val.unwrap().flush()
}

///|
fn fixture_command_host(
  on_frame~ : () -> Unit = () => (),
) -> (&@cmd.Scheduler, () -> Unit) {
  let saved : Ref[&@cmd.Scheduler?] = Ref(None)
  let close = fixture_command_dom_begin(
    test_dom_loader(test_dom_package_path()),
    id => {
      @rabbita.new(() => {
        let (state, _) = @rabbita.create_state_with_init(
          init=_ => {
            (false, @cmd.custom_cmd(scheduler => saved.val = Some(scheduler)))
          },
          update=(state, _message : Unit, _emit) => (state, @cmd.none),
        )
        state.map(_ => @html.text(""))
      }).mount(id)
    },
    on_frame,
  )
  (saved.val.unwrap(), close)
}

///|
fn fixture_run_command(scheduler : &@cmd.Scheduler, command : @cmd.Cmd) -> Unit {
  scheduler.add(command)
  fixture_command_flush()
}
