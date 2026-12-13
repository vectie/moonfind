///|
fn[T] web(value : T) -> @js.Value {
  @js.Value::cast_from(value)
}

///|
fn web_global(key : String) -> @js.Value {
  @js.globalThis.get_with_string(key)
}

///|
fn web_call(
  obj : @js.Value,
  name : String,
  args : FixedArray[@js.Value],
) -> @js.Value {
  obj.apply_with_string(name, args)
}

///|
fn web_defined(x : @js.Value) -> Bool {
  !x.is_undefined() && !x.is_null()
}

///|
fn web_attr(obj : @js.Value, key : String) -> String {
  let x : @js.Value = obj.get_with_string(key)
  if x.is_string() {
    x.cast()
  } else {
    ""
  }
}

///|
fn web_try(fallback : String, run : () -> String) -> String {
  @js.Error_::wrap(() => web(run()), map_ok=v => v.cast()) catch {
    _ => fallback
  }
}

///|
/// Match the Unicode case mapping of each individual scalar. In particular
/// splitting a search term must not change a Greek sigma at the end of a word.
fn search_lower(value : String) -> String {
  let out = StringBuilder()
  for c in value {
    out.write_string(web_call(web(c.to_string()), "toLowerCase", []).cast())
  }
  out.to_string()
}

///|
fn web_download(
  content : @js.Value,
  name : String,
  mime : String,
  failure : String,
  unavailable~ : String = "",
) -> String {
  let mut url = ""
  let mut link = web_global("undefined")
  let result = web_try(failure, () => {
    let doc = web_global("document")
    let address = web_global("URL")
    if !web_defined(doc) ||
      !web_defined(address.get_with_string("createObjectURL")) {
      return if unavailable.is_empty() { failure } else { unavailable }
    }
    let blob : @js.Value = @js.globalThis.new_with_string("Blob", [
      web(FixedArray::make(1, content)),
      try! @js.Value::from_json({ "type": mime + ";charset=utf-8" }),
    ])
    url = web_call(address, "createObjectURL", [blob]).cast()
    link = web_call(doc, "createElement", [web("a")])
    link.set_with_string("href", url)
    link.set_with_string("download", name)
    ignore(web_call(doc.get_with_string("body"), "appendChild", [link]))
    ignore(web_call(link, "click", []))
    ""
  })
  if web_defined(link) {
    ignore(
      web_try("", () => {
        ignore(web_call(link, "remove", []))
        ""
      }),
    )
  }
  if !url.is_empty() {
    let release = () => {
      ignore(web_call(web_global("URL"), "revokeObjectURL", [web(url)]))
    }
    ignore(web_call(@js.globalThis, "setTimeout", [web(release), web(1000)]))
  }
  result
}

///|
/// A guarded write requires the last observed bytes, including whether the
/// key was present. Do not silently overwrite another tab's edits.
fn storage_write(
  key : String,
  value : String,
  unavailable : String,
  unverified : String,
  failed : String,
  compare~ : (Bool, String, String)? = None,
) -> String {
  web_try(failed, () => {
    let store = web_global("localStorage")
    if !web_defined(store) {
      return unavailable
    }
    fn read() {
      web_call(store, "getItem", [web(key)])
    }
    if compare is Some((present, expected, conflict)) {
      let old = read()
      if (if present {
          !old.is_string() || old.cast() != expected
        } else {
          !old.is_null()
        }) {
        return conflict
      }
    }
    ignore(web_call(store, "setItem", [web(key), web(value)]))
    let current = read()
    if !current.is_string() || current.cast() != value {
      unverified
    } else {
      ""
    }
  })
}

///|
fn web_location(key : String) -> String {
  let location = web_global("location")
  if web_defined(location) {
    web_attr(location, key)
  } else {
    ""
  }
}

///|
fn web_url(value : String) -> @js.Value {
  @js.globalThis.new_with_string("URL", [value])
}

///|
fn web_param(source : @js.Value, name : String) -> String {
  let field = web_call(source, "get", [web(name)])
  if field.is_string() {
    field.cast()
  } else {
    ""
  }
}

///|
fn web_series_url(
  base : String,
  series_id : String,
  phase_id : String,
) -> @js.Value {
  let url = web_url(base)
  let params : @js.Value = url.get_with_string("searchParams")
  ignore(web_call(params, "set", [web("series"), web(series_id)]))
  if !phase_id.is_empty() {
    ignore(web_call(params, "set", [web("phase"), web(phase_id)]))
  }
  url
}

///|
fn web_loopback(host : String) -> Bool {
  host is ("[::1]" | "::1" | "localhost" | "127.0.0.1")
}

///|
fn web_gateway_candidate() -> String {
  let mut runtime = web_global("__MOONFIND_RUNTIME_CONFIG__")
  if !web_defined(runtime) {
    runtime = web_global("__MOONCLAW_RUNTIME_CONFIG__")
  }
  for key in ["__MOONFIND_GATEWAY_BASE__", "__MOONCLAW_GATEWAY_BASE__"] {
    let candidate = web_attr(@js.globalThis, key)
    if !candidate.trim().is_empty() {
      return candidate
    }
  }
  if web_defined(runtime) {
    for key in ["gatewayBase", "gateway_base"] {
      let candidate = web_attr(runtime, key)
      if !candidate.trim().is_empty() {
        return candidate
      }
    }
  }
  let doc = web_global("document")
  if web_defined(doc) {
    let meta = web_call(doc, "querySelector", [
      web("meta[name='moonclaw-gateway-base']"),
    ])
    if web_defined(meta) && !web_attr(meta, "content").trim().is_empty() {
      return web_attr(meta, "content")
    }
  }
  web_param(
    @js.globalThis.new_with_string("URLSearchParams", [web_location("search")]),
    "gateway_base",
  )
}

///|
/// The browser's regular expression engine supplies Unicode character classes
/// and capture groups. Patterns are fixed by the input format.
fn web_regex(pattern : String, flags~ : String = "") -> @js.Value {
  @js.globalThis.new_with_string("RegExp", [pattern, flags])
}

///|
fn web_test(value : String, pattern : String, flags~ : String = "") -> Bool {
  web_call(web_regex(pattern, flags~), "test", [web(value)]).cast()
}

///|
fn web_replace(
  value : String,
  pattern : String,
  replacement : String,
  flags~ : String = "g",
) -> String {
  web_call(web(value), "replace", [web_regex(pattern, flags~), web(replacement)]).cast()
}

///|
fn web_trim(value : String) -> String {
  web_call(web(value), "trim", []).to_string()
}
