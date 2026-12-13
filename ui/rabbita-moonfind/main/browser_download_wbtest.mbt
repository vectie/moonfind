///|
fn fixture_error(message : String) -> Unit {
  let signal = web_call(web_global("AbortSignal"), "abort", [web(message)])
  ignore(web_call(signal, "throwIfAborted", []))
}

///|
let choice_values : Map[String, String] = Map([])

///|
let choice_mode : Ref[String] = Ref("ok")

///|
let old_storage : Ref[@js.Value] = Ref(web_global("undefined"))

///|
priv struct DownloadCapture {
  mut old_doc : @js.Value
  mut old_create : @js.Value
  mut old_revoke : @js.Value
  mut name : String
  mut clicked : Bool
  mut blob : @js.Value
  mut removed : Bool
}

///|
let observed_download : DownloadCapture = {
  old_doc: web_global("undefined"),
  old_create: web_global("undefined"),
  old_revoke: web_global("undefined"),
  name: "",
  clicked: false,
  blob: web_global("undefined"),
  removed: false,
}

///|
fn begin_download_test(mode : String) -> Unit {
  let state = observed_download
  let url = web_global("URL")
  state.old_doc = fixture_property("document")
  state.old_create = url.get_with_string("createObjectURL")
  state.old_revoke = url.get_with_string("revokeObjectURL")
  state.name = ""
  state.clicked = false
  state.removed = false
  state.blob = web_global("undefined")
  url.set_with_string("createObjectURL", (blob : @js.Value) => {
    if mode == "create" {
      fixture_error("create failure")
    }
    let prototype : @js.Value = web_global("Blob").get_with_string("prototype")
    let real : Bool = web_call(prototype, "isPrototypeOf", [blob]).cast()
    if !real {
      fixture_error("not a real Blob")
    }
    state.blob = blob
    "blob:fixture"
  })
  url.set_with_string("revokeObjectURL", (_url : String) => ())
  let doc = try! @js.Value::from_json({ "body": {} })
  let body : @js.Value = doc.get_with_string("body")
  body.set_with_string("appendChild", (_link : @js.Value) => ())
  doc.set_with_string("createElement", (tag : String) => {
    if tag != "a" {
      fixture_error("Expected an anchor")
    }
    let link = @js.Object::new().to_value()
    link.set_with_string("remove", () => state.removed = true)
    link.set_with_string("click", () => {
      if mode == "click" {
        fixture_error("click failure")
      }
      state.name = web_attr(link, "download")
      state.clicked = true
    })
    link
  })
  fixture_set("document", doc)
}

///|
fn end_download_test() -> Unit {
  let state = observed_download
  fixture_restore("document", state.old_doc)
  let url = web_global("URL")
  url.set_with_string("createObjectURL", state.old_create)
  url.set_with_string("revokeObjectURL", state.old_revoke)
}

///|
async fn verify_download(
  expected : Bytes,
  name : String,
  mime : String,
  evidence : String,
  receipt~ : String = "download-receipt.json",
  file~ : String = "",
  exclusive~ : Bool = false,
) -> String {
  let state = observed_download
  guard state.clicked &&
    state.removed &&
    state.name == name &&
    web_defined(state.blob) else {
    return "Download metadata mismatch"
  }
  let actual = web_attr(state.blob, "type")
  guard mime.is_empty() || actual == mime else {
    return "Download MIME mismatch"
  }
  let bytes = read_local_file(state.blob)
  guard bytes == expected else {
    return "Downloaded bytes differ from the expected Blob"
  }
  if !test_env(evidence).is_empty() {
    let filename = if file.is_empty() { name } else { file }
    save_fixture(evidence, filename, bytes, exclusive~)
    let disk : FixedArray[Byte] = web_call(test_module("fs"), "readFileSync", [
      web(test_env(evidence) + "/" + filename),
    ]).cast()
    assert_eq(Bytes::from_array(disk), expected)
    if receipt != "" {
      let result : Json = {
        "filename": name,
        "mime": actual,
        "bytes": bytes.length(),
        "sha256": fixture_digest(@hex.encode(bytes))[7:].to_owned(),
        "real_blob": true,
        "readback_equal": true,
        "exact_utf8_match": true,
      }
      save_fixture(evidence, receipt, result.stringify(indent=2), exclusive~)
    }
  }
  ""
}
