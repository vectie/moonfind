///|
priv struct Input {
  name : String
  bytes : Bytes
}

///|
priv struct Bundle {
  files : Map[String, Bytes]
  preview : Json
}

///|
fn object(raw : Json) -> Map[String, Json] raise {
  guard raw is Object(value) else { fail("Expected an object") }
  value
}

///|
fn exact(raw : Json, names : Array[String]) -> Map[String, Json] raise {
  let obj = object(raw)
  guard obj.length() == names.length() &&
    names.iter().all(name => obj.contains(name)) else {
    fail("Use exactly " + names.join(", "))
  }
  obj
}

///|
fn merge(base : Json, extra : Json) -> Json {
  let obj = (try! object(base)).copy()
  for key, value in (try! object(extra)) {
    obj[key] = value
  }
  Json(obj)
}

///|
fn string_value(raw : Json) -> String raise {
  guard raw is String(s) else { fail("Expected a string") }
  s
}

///|
fn text(raw : Json, max : Int32) -> String raise {
  let s = string_value(raw)
  guard s.length() <= max && !trimmed(s).is_empty() else {
    fail("Expected nonblank text up to \{max} characters")
  }
  s
}

///|
fn entries(raw : Json, min : Int32, max : Int32) -> Array[Json] raise {
  guard raw is Array(values) && values.length() >= min && values.length() <= max else {
    fail("Expected \{min}–\{max} entries")
  }
  values
}

///|
fn source_check(
  meta : Map[String, Json],
  access~ : Bool = true,
  time~ : Int32 = 80,
) -> Unit raise {
  ignore(text(meta["origin"], 2000))
  ignore(text(meta["captured_at"], time))
  ignore(text(meta["restrictions"], 2000))
  guard !access || meta["access"] == Json("permitted") else {
    fail("Source access must be permitted")
  }
}

///|
fn source_csv(
  tool : String,
  data : Input,
  raw : Json,
  keys : Array[String],
) -> (Table, Map[String, Json]) raise {
  ignore(text(Json(data.name), 512))
  guard basename(data.name) == data.name &&
    data.name.to_lower().has_suffix(".csv") else {
    fail("Choose a local CSV basename")
  }
  let plan = exact(raw, ["contract_id", "source", ..keys])
  let kind = if tool == "correct" { "correction" } else { tool }
  guard plan["contract_id"] == Json("moonfind.csv-" + kind + "-plan.v1") else {
    fail("Unsupported plan contract")
  }
  guard tool == "bibliography" || pretty(raw).length() <= 16384 else {
    fail("Plan exceeds 16 KiB")
  }
  let fields = ["origin", "captured_at", "restrictions"]
  if tool != "bibliography" {
    fields.push("access")
  }
  source_check(
    exact(plan["source"], fields),
    access=tool != "bibliography",
    time=if tool == "pivot" { 2000 } else { 80 },
  )
  (parse_csv(data.bytes), plan)
}

///|
fn select_records(table : Table, value : Json) -> Array[Int32] raise {
  let numbers : Array[Int32] = @json.from_json(value)
  guard !numbers.is_empty() &&
    numbers.length() <= 512 &&
    Set::from_array(numbers).length() == numbers.length() &&
    numbers.iter().all(n => n >= 2 && n <= table.rows.length() + 1) else {
    fail("Choose unique existing data records, with header at record 1")
  }
  numbers
}

///|
fn descriptor(name : String, bytes : Bytes) -> Json {
  { "file": name, "bytes": bytes.length(), "digest": digest(bytes) }
}

///|
fn sizes(files : Map[String, Bytes]) -> Json {
  let items : Array[Json] = [
    for name, bytes in files if name != "manifest.json" => {
      { "name": name, "bytes": bytes.length() }
    }
  ]
  Json(items)
}

///|
fn finish_bundle(
  tool : String,
  files : Map[String, Bytes],
  output_name : String,
  output : Bytes,
  provenance : Json,
) -> Unit raise {
  guard output.length() <= 32768 else { fail(output_name + " exceeds 32 KiB") }
  let info = pretty(provenance)
  guard info.length() <= 32768 else { fail("Provenance exceeds 32 KiB") }
  files[output_name] = output
  files["provenance.json"] = info
  let kind = if tool == "correct" { "correction" } else { tool }
  let metadata : Map[String, Json] = {
    "contract_id": Json("moonfind.csv-" + kind + "-bundle.v1"),
  }
  if !(tool is ("pivot" | "recode" | "consolidate")) {
    metadata["complete"] = Json(true)
  }
  let items : Array[Json] = [
    for name, bytes in files => {
      { "name": name, "bytes": bytes.length(), "digest": digest(bytes) }
    }
  ]
  metadata["files"] = Json(items)
  if tool != "pivot" {
    metadata["limitations"] = limitations(tool)
  }
  files["manifest.json"] = pretty(Json(metadata))
}
