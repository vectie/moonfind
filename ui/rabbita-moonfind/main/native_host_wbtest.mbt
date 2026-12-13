///|
fn test_module(key : String) -> @js.Value {
  web_call(web_global("process"), "getBuiltinModule", [web(key)])
}

///|
fn test_env(key : String) -> String {
  web_attr(web_global("process").get_with_string("env"), key)
}

///|
fn read_fixture(key : String) -> String {
  web_call(test_module("fs"), "readFileSync", [web(test_env(key)), web("utf8")]).cast()
}

///|
fn[T] save_fixture(
  key : String,
  name : String,
  data : T,
  exclusive~ : Bool = false,
) -> Unit {
  let dir = test_env(key)
  if dir.is_empty() {
    return
  }
  let file = web(dir + "/" + name)
  let opts = try! @js.Value::from_json({
    "flag": if exclusive {
      "wx"
    } else {
      "w"
    },
  })
  ignore(web_call(test_module("fs"), "writeFileSync", [file, web(data), opts]))
}

///|
fn fixture_digest(hex : String) -> String {
  let hash = web_call(test_module("crypto"), "createHash", [web("sha256")])
  ignore(web_call(hash, "update", [web(try! @hex.decode(hex))]))
  "sha256:" + web_call(hash, "digest", [web("hex")]).to_string()
}

///|
priv struct NativeTransport {
  mut base : String
  mut old : @js.Value
  mut drop : Bool
  requests : Array[Json]
}

///|
let native_transport : NativeTransport = {
  base: "",
  old: web_global("undefined"),
  drop: false,
  requests: [],
}

///|
fn test_curl(path : String, verb : String, data : String?) -> @js.Value raise {
  let args = [
    "--noproxy", "*", "--fail-with-body", "--silent", "--show-error", "--max-time",
    "10", "-X", verb,
  ]
  if data is Some(_) {
    args.push("-H")
    args.push("Content-Type: application/json")
    args.push("--data-binary")
    args.push("@-")
  }
  args.push(native_transport.base + path)
  let opts = @js.Value::from_json({ "input": data.unwrap_or("") })
  let list = @js.Value::from_json(Json(args))
  @js.Error_::wrap(() => {
    web_call(test_module("child_process"), "execFileSync", [
      web("curl"),
      list,
      opts,
    ])
  })
}

///|
fn test_native_request(
  raw : @js.Value,
  opts : @js.Value,
  brief : Bool,
) -> @js.Value raise {
  let target : @js.Value = @js.globalThis.new_with_string("URL", [
    raw,
    web("http://localhost.test/"),
  ])
  let path = web_attr(target, "pathname")
  let verb = if web_defined(opts) && web_attr(opts, "method") != "" {
    web_attr(opts, "method")
  } else {
    "GET"
  }
  let data : @js.Value = if web_defined(opts) {
    opts.get_with_string("body")
  } else {
    web_global("undefined")
  }
  // Rabbita sends UTF-8 Uint8Array bodies as well as strings. Decode bytes
  // before calling the native fixture, preserving every original request byte.
  let body : String? = if !web_defined(data) {
    None
  } else if data.is_string() {
    Some(data.cast())
  } else {
    let bytes : FixedArray[Byte] = data.cast()
    Some(@utf8.decode(Bytes::from_array(bytes)))
  }
  if brief {
    guard path.has_prefix("/api/v1/briefs") else {
      fail("Non-brief request forbidden")
    }
    native_transport.requests.push({
      "path": path,
      "method": verb,
      "body": Json(body),
    })
  } else {
    guard verb == "GET" &&
      ["/api/v1/workspace", "/api/v1/model-route", "/api/v1/delivery"].contains(
        path,
      ) else {
      fail("Mutation or unexpected route forbidden")
    }
    native_transport.requests.push({ "path": path, "method": verb })
  }
  let bytes = test_curl(path, verb, body)
  if native_transport.drop {
    native_transport.drop = false
    fail("Simulated response loss after native host persisted the request")
  }
  @js.globalThis.new_with_string("Response", [bytes])
}

///|
fn install_native_fixture(brief : Bool) -> Bool {
  let base = test_env(
    if brief {
      "MOONFIND_BRIEF_NATIVE_URL"
    } else {
      "MOONFIND_REVIEW_NATIVE_URL"
    },
  )
  if base.is_empty() {
    return false
  }
  guard web_test(base, "^http://127\\.0\\.0\\.1:[0-9]+$") else {
    abort("localhost fixture required")
  }
  native_transport.base = base
  native_transport.old = web_global("fetch")
  native_transport.requests.clear()
  native_transport.drop = false
  @js.globalThis.set_with_string("fetch", (path : @js.Value, opts : @js.Value) => {
    @js.Promise::from_async(() => test_native_request(path, opts, brief))
  })
  true
}

///|
fn fixture_property(name : String) -> @js.Value {
  web_call(web_global("Object"), "getOwnPropertyDescriptor", [
    @js.globalThis,
    web(name),
  ])
}

///|
fn fixture_restore(name : String, value : @js.Value) -> Unit {
  if web_defined(value) {
    ignore(
      web_call(web_global("Object"), "defineProperty", [
        @js.globalThis,
        web(name),
        value,
      ]),
    )
  } else {
    ignore(
      web_call(web_global("Reflect"), "deleteProperty", [
        @js.globalThis,
        web(name),
      ]),
    )
  }
}

///|
fn fixture_set(name : String, value : @js.Value) -> Unit {
  let desc = try! @js.Value::from_json({
    "writable": true,
    "configurable": true,
  })
  desc.set_with_string("value", value)
  fixture_restore(name, desc)
}

///|
let fixture_location : Ref[@js.Value] = Ref(web_global("undefined"))
