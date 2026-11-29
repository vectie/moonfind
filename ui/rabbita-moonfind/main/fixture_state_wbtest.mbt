///|
priv struct TestModel[T](T)

///|
impl[T] Eq for TestModel[T] with fn equal(_, _) {
  false
}

///|
fn[M, Message] test_state_component(
  model~ : M,
  update~ : (@rabbita.Emit[Message], Message, M) -> (@rabbita.Cmd, M),
  view~ : (@rabbita.Emit[Message], M) -> @rabbita.Html,
) -> () -> @rabbita.Val[@rabbita.Html] {
  () => {
    let (state, emit) = @rabbita.create_state(TestModel(model), update=(
      state,
      message,
      emit,
    ) => {
      let (command, next) = update(emit, message, state.0)
      (TestModel(next), command)
    })
    state.map(state => view(emit, state.0))
  }
}
