///|
priv struct AppModel(Model)

///|
impl Eq for AppModel with fn equal(_, _) {
  false
}

///|
fn main {
  @rabbita.new(() => {
    let (model, emit) = @rabbita.create_state_with_init(
      init=emit => {
        let model = initial_model()
        let command = if browser_brief_mode() {
          brief_catalog_command(emit, model.brief.generation)
        } else {
          @rabbita.batch([
            load_research_jobs(emit),
            brief_catalog_command(emit, model.brief.generation),
            load_workspace_snapshot(emit, model.workspace_generation),
            load_series_catalog(emit),
            load_moonflow_receiver(
              emit,
              model.moonflow_run_id,
              model.moonflow_handoff_token,
            ),
          ])
        }
        (AppModel(model), command)
      },
      update=(model, message, emit) => {
        let (command, next) = update(emit, message, model.0)
        (AppModel(next), command)
      },
    )
    model.map(model => view(emit, model.0))
  }).mount("app")
}
