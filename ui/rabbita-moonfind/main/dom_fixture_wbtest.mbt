///|
priv struct BrowserFixture {
  win : @js.Value
  doc : @js.Value
  root : @js.Value
  saved : Map[String, @js.Value]
  microtasks : Array[() -> Unit]
  frames : Array[(Int32) -> Unit]
  on_frame : () -> Unit
  mut draining : Bool
}

///|
fn web_list(obj : @js.Value) -> Array[@js.Value] {
  let size : Int32 = obj.get_with_string("length")
  [
    for i in 0..<size => obj.get_with_index(i)
  ]
}

///|
fn browser_fixture(
  loader : @js.Value,
  id : String,
  on_frame~ : () -> Unit = () => (),
  primary~ : Bool = false,
  projection~ : Bool = false,
) -> BrowserFixture {
  let module_ : @js.Value = loader.apply(["jsdom"])
  let path = web_location("pathname")
  let url = "http://localhost.test" +
    (if path.has_prefix("/") { path } else { "/" })
  let page : @js.Value = module_.new_with_string("JSDOM", [
    web(
      "<!doctype html><html><body><div id=\"" + id + "\"></div></body></html>",
    ),
    try! @js.Value::from_json({ "url": url, "pretendToBeVisual": true }),
  ])
  let win : @js.Value = page.get_with_string("window")
  let doc : @js.Value = win.get_with_string("document")
  let root = web_call(doc, "getElementById", [web(id)])
  let saved : Map[String, @js.Value] = Map([])
  let env : BrowserFixture = {
    win,
    doc,
    root,
    saved,
    microtasks: [],
    frames: [],
    on_frame,
    draining: false,
  }
  let names = [
    "window", "document", "navigator", "location", "history", "Node", "Element",
    "HTMLElement", "SVGElement", "Event", "MouseEvent", "InputEvent", "KeyboardEvent",
    "CustomEvent", "Text", "DocumentFragment", "MutationObserver",
  ]
  for
    item in web_list(
      web_call(web_global("Object"), "getOwnPropertyNames", [win]),
    ) {
    let key = item.to_string()
    if (key.has_prefix("HTML") || key.has_prefix("SVG")) &&
      key.has_suffix("Element") &&
      !names.contains(key) {
      names.push(key)
    }
  }
  if !primary {
    names.push("requestAnimationFrame")
    names.push("cancelAnimationFrame")
    let previous = web_global("window")
    if web_defined(previous) {
      let events : @js.Value = previous.get_with_string("EventSource")
      if web_defined(events) {
        win.set_with_string("EventSource", events)
      }
    }
    let old = web_global("document")
    if !projection && web_defined(old) {
      let get : @js.Value = doc.get_with_string("getElementById")
      doc.set_with_string("getElementById", (name : String) => {
        let node = web_call(get, "call", [doc, web(name)])
        if web_defined(node) ||
          !web_defined(old.get_with_string("getElementById")) {
          node
        } else {
          web_call(old, "getElementById", [web(name)])
        }
      })
    }
    win.set_with_string("queueMicrotask", (fn_ : () -> Unit) => {
      if !projection {
        env.microtasks.push(fn_)
      }
    })
    win.set_with_string("requestAnimationFrame", (frame : (Int32) -> Unit) => {
      env.frames.push(frame)
      env.frames.length()
    })
    win.set_with_string("cancelAnimationFrame", (_id : Int32) => ())
  }
  if projection {
    saved["fetch"] = fixture_property("fetch")
    fixture_set(
      "fetch",
      web(() => fixture_error("DOM projection must not make network requests")),
    )
  }
  for key in names {
    saved[key] = fixture_property(key)
    fixture_set(
      key,
      if key == "window" {
        win
      } else {
        win.get_with_string(key)
      },
    )
  }
  env
}

///|
fn BrowserFixture::flush(self : BrowserFixture) -> Unit {
  if self.draining {
    return
  }
  self.draining = true
  defer {
    self.draining = false
  }
  let mut ticks = 0
  while !self.microtasks.is_empty() || !self.frames.is_empty() {
    ticks += 1
    guard ticks <= 1000 else { abort("Unbounded fixture command loop") }
    if !self.microtasks.is_empty() {
      self.microtasks.remove(0)()
    } else {
      (self.on_frame)()
      self.frames.remove(0)(0)
    }
  }
}

///|
fn BrowserFixture::close(self : BrowserFixture) -> Unit {
  ignore(web_call(self.win, "close", []))
  for name, desc in self.saved {
    fixture_restore(name, desc)
  }
}

///|
let primary_fixture : Ref[BrowserFixture?] = Ref(None)

///|
let mounted_fixture : Ref[BrowserFixture?] = Ref(None)

///|
let screen_events : Array[Json] = []

///|
fn escape_fixture(text : String, attribute~ : Bool = false) -> String {
  let escaped = text
    .replace_all(old="&", new="&amp;")
    .replace_all(old="<", new="&lt;")
    .replace_all(old=">", new="&gt;")
  if attribute {
    escaped
    .replace_all(old="\"", new="&quot;")
    .replace_all(old="'", new="&#39;")
  } else {
    escaped
  }
}

///|
let fixture_void : Array[String] = [
  "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param",
  "source", "track", "wbr",
]

///|
let fixture_boolean : Array[String] = [
  "open", "checked", "disabled", "selected", "required", "multiple", "autofocus",
  "readonly", "hidden", "controls", "loop", "muted", "autoplay", "async", "defer",
  "novalidate", "formnovalidate", "reversed", "ismap", "nomodule", "allowfullscreen",
  "playsinline",
]

///|
/// Read live form properties and canonicalize only element syntax. Text,
/// authored comments and template fragments come from the mounted DOM.
fn fixture_markup(
  node : @js.Value,
  out : StringBuilder,
  markers : @js.Value,
) -> Unit {
  let kind : Int32 = node.get_with_string("nodeType")
  if kind == 3 {
    let parent : @js.Value = node.get_with_string("parentElement")
    let raw = web_defined(parent) &&
      web_attr(parent, "namespaceURI") == "http://www.w3.org/1999/xhtml" &&
      web_attr(parent, "localName") is ("script" | "style")
    let text = web_attr(node, "data")
    return out.write_string(if raw { text } else { escape_fixture(text) })
  }
  if kind == 8 {
    if !web_call(markers, "has", [node]).cast() {
      out.write_string("<!--" + web_attr(node, "data") + "-->")
    }
    return
  }
  let name = web_attr(node, "localName")
  if kind == 1 {
    let attrs : Map[String, String] = Map([])
    for attr in web_list(node.get_with_string("attributes")) {
      attrs[web_attr(attr, "name")] = web_attr(attr, "value")
    }
    if name == "input" {
      let value = web_attr(node, "value")
      if !value.is_empty() || attrs.contains("value") {
        attrs["value"] = value
      }
    }
    if name == "input" || name == "option" {
      let key = if name == "input" { "checked" } else { "selected" }
      let enabled : Bool = node.get_with_string(key)
      if enabled {
        attrs[key] = ""
      } else {
        attrs.remove(key)
      }
    }
    out.write_string("<" + name)
    if name == "svg" &&
      web_attr(node, "namespaceURI") == "http://www.w3.org/2000/svg" &&
      !attrs.contains("xmlns") {
      out.write_string(" xmlns=\"http://www.w3.org/2000/svg\"")
    }
    for key, value in attrs {
      out.write_string(" " + key)
      if !value.is_empty() || !fixture_boolean.contains(key) {
        out.write_string("=\"" + escape_fixture(value, attribute=true) + "\"")
      }
    }
    out.write_char('>')
    if web_attr(node, "namespaceURI") == "http://www.w3.org/1999/xhtml" &&
      fixture_void.contains(name) {
      return
    }
  }
  if name == "textarea" {
    out.write_string(escape_fixture(web_attr(node, "value")))
  } else {
    let tree = if name == "template" &&
      web_defined(node.get_with_string("content")) {
      node.get_with_string("content")
    } else {
      node
    }
    for child in web_list(tree.get_with_string("childNodes")) {
      fixture_markup(child, out, markers)
    }
  }
  if kind == 1 {
    out.write_string("</" + name + ">")
  }
}
