///|
fn[T] js(value : T) -> @js.Value {
  @js.Value::cast_from(value)
}

///|
fn call(
  obj : @js.Value,
  key : String,
  args : FixedArray[@js.Value],
) -> @js.Value {
  obj.apply_with_string(key, args)
}

///|
fn io_call(
  obj : @js.Value,
  key : String,
  args : FixedArray[@js.Value],
) -> @js.Value raise {
  @js.Error_::wrap(() => call(obj, key, args)) catch {
    error => fail(key + ": " + error.to_string())
  }
}

///|
fn builtin(name : String) -> @js.Value {
  call(@js.globalThis.get_with_string("process"), "getBuiltinModule", [js(name)])
}

///|
fn digest(bytes : Bytes) -> String {
  let hash = call(builtin("crypto"), "createHash", [js("sha256")])
  ignore(call(hash, "update", [js(bytes)]))
  "sha256:" + call(hash, "digest", [js("hex")]).to_string()
}

///|
fn pretty(data : Json) -> Bytes {
  @utf8.encode(data.stringify(indent=2) + "\n")
}

///|
fn resolve(path : String) -> String {
  let paths = builtin("path")
  let cwd = call(@js.globalThis.get_with_string("process"), "cwd", []).to_string()
  let parent = @env.get_env_var("PWD").unwrap_or(cwd)
  // moon -C changes process.cwd(). Only rebase repository-root invocations.
  let base = if call(paths, "resolve", [js(parent), js("ui/rabbita-moonfind")]).to_string() ==
    cwd {
    parent
  } else {
    cwd
  }
  call(paths, "resolve", [js(base), js(path)]).to_string()
}

///|
fn basename(path : String) -> String {
  call(builtin("path"), "basename", [js(path)]).to_string()
}

///|
fn read_bounded(path : String, max : Int32) -> Bytes raise {
  let fs = builtin("fs")
  let constants : @js.Value = fs.get_with_string("constants")
  let fd = io_call(fs, "openSync", [
    js(path),
    constants.get_with_string("O_NONBLOCK"),
  ])
  defer ignore(call(fs, "closeSync", [fd]))
  let stat = io_call(fs, "fstatSync", [fd])
  let regular : Bool = call(stat, "isFile", []).cast()
  let size : Double = stat.get_with_string("size")
  guard regular && size > 0 && size <= max.to_double() else {
    fail("Choose a regular file of 1–\{max} bytes")
  }
  let buf = FixedArray::make(max + 1, b'\x00')
  let mut n = 0
  while n < buf.length() {
    let count : Int32 = io_call(fs, "readSync", [
      fd,
      js(buf),
      js(n),
      js(buf.length() - n),
    ]).cast()
    if count == 0 {
      break
    }
    n += count
  }
  guard n > 0 && n <= max else {
    fail("Input changed size or exceeds \{max} bytes")
  }
  Bytes::from_array(buf[:n])
}

///|
fn write_files(path : String, files : Map[String, Bytes]) -> Unit raise {
  let fs = builtin("fs")
  ignore(
    io_call(fs, "mkdirSync", [
      js(path),
      try! @js.Value::from_json({ "mode": 448 }),
    ]),
  )
  for name, data in files {
    let file = call(builtin("path"), "join", [js(path), js(name)])
    ignore(
      io_call(fs, "writeFileSync", [
        file,
        js(data),
        try! @js.Value::from_json({ "flag": "wx", "mode": 384 }),
      ]),
    )
  }
}

///|
fn trimmed(text : String) -> String {
  call(js(text), "trim", []).cast()
}

///|
fn normalized(text : String) -> String {
  call(js(text), "normalize", [js("NFC")]).cast()
}
