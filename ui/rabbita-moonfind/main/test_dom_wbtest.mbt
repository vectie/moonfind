///|
fn test_dom_loader(path : String) -> @js.Value {
  web_call(test_module("module"), "createRequire", [web(path)])
}

///|
fn test_dom_package_path() -> String {
  web_call(web_global("process"), "cwd", []).to_string() + "/package.json"
}

///|
fn test_dom_snapshot(loader : @js.Value, mount : (String) -> Unit) -> String {
  let env = browser_fixture(loader, "rabbita-test-root", projection=true)
  defer env.close()
  let markers : @js.Value = @js.globalThis.new_with_string(
    "WeakSet",
    FixedArray::make(0, web("")),
  )
  let create : @js.Value = env.doc.get_with_string("createComment")
  env.doc.set_with_string("createComment", (label : String) => {
    let node = web_call(create, "call", [env.doc, web(label)])
    if label == "[" || label == "]" {
      ignore(web_call(markers, "add", [node]))
    }
    node
  })
  mount("rabbita-test-root")
  let out = StringBuilder()
  for child in web_list(env.root.get_with_string("childNodes")) {
    fixture_markup(child, out, markers)
  }
  out.to_string()
}

///|
fn render_test_dom(root : () -> @rabbita.Val[@rabbita.Html]) -> String {
  test_dom_snapshot(test_dom_loader(test_dom_package_path()), fn(id) {
    @rabbita.new(root).mount(id)
  })
}
