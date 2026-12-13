///|
let usage : String =
  #|MoonFind local converters
  #|  moon -C ui/rabbita-moonfind run converters -- TOOL inspect --csv INPUT.csv
  #|  moon -C ui/rabbita-moonfind run converters -- TOOL preview --csv INPUT.csv --plan PLAN.json
  #|  moon -C ui/rabbita-moonfind run converters -- TOOL convert --csv INPUT.csv --plan PLAN.json --out-dir NEW_DIRECTORY
  #|Tools: append, bibliography, consolidate, correct, pivot, recode, unpivot.
  #|For children use --json INPUT.json instead of --csv, with either an array or a map plan.
  #|Append takes two to eight --csv inputs in source order for preview and convert.
  #|Use a new output directory. Keep the original files and provenance with derived evidence.

///|
fn inspect_csv(tool : String, data : Input) -> Json raise {
  let table = Json(parse_csv(data.bytes))
  let hash = digest(data.bytes)
  match tool {
    "correct" =>
      merge(
        merge(
          {
            "contract_id": "moonfind.csv-correction-inspect.v1",
            "source_digest": hash,
            "bytes": data.bytes.length(),
          },
          table,
        ),
        {
          "numbering": "Logical records: header is 1; first data record is 2. Embedded newlines do not increment the record number.",
        },
      )
    "recode" => table
    "append" => merge({ "name": data.name, "digest": hash }, table)
    "pivot" => merge({ "name": data.name }, table)
    "consolidate" => merge({ "digest": hash }, table)
    _ => merge({ "original_name": data.name, "digest": hash }, table)
  }
}

///|
fn convert(tool : String, inputs : Array[Input], plan : Json) -> Bundle raise {
  guard !inputs.is_empty() else { fail(usage) }
  match tool {
    "children" => children(inputs[0], plan)
    "append" => append_tables(inputs, plan)
    "pivot" => pivot(inputs[0], plan)
    "unpivot" => unpivot(inputs[0], plan)
    "correct" => correct(inputs[0], plan)
    "consolidate" => consolidate(inputs[0], plan)
    "recode" => recode(inputs[0], plan)
    "bibliography" => bibliography(inputs[0], plan)
    _ => fail(usage)
  }
}

///|
fn conversion_receipt(
  tool : String,
  out : String,
  bundle : Bundle,
) -> Json raise {
  let summary = object(bundle.preview)
  let files = Json(bundle.files.keys().to_array())
  match tool {
    "children" =>
      {
        "directory": out,
        "output_count": summary["output_count"],
        "skipped_parent_count": summary["skipped_parent_count"],
        "files": files,
        "installed_intake_run": false,
      }
    "pivot" => { "directory": out, "output_count": summary["output_count"] }
    "recode" | "correct" => { "directory": out, "files": files }
    "bibliography" =>
      {
        "directory": out,
        "selected_count": summary["selected_count"],
        "files": files,
        "native_intake_save_run": false,
      }
    "unpivot" =>
      {
        "directory": out,
        "output_count": summary["output_count"],
        "files": files,
        "native_intake_save_run": false,
      }
    "consolidate" =>
      {
        "directory": out,
        "output_count": summary["output_count"],
        "omitted_count": summary["omitted_count"],
        "files": files,
        "installed_intake_run": false,
      }
    _ =>
      {
        "directory": out,
        "output_count": summary["output_count"],
        "files": files,
        "installed_intake_run": false,
      }
  }
}

///|
fn parse_plan(bytes : Bytes) -> Json raise {
  guard bytes.length() <= 16384 else { fail("Plan exceeds 16 KiB") }
  @json.parse(@utf8.decode(bytes, ignore_bom=true), reject_duplicate_keys=true)
}

///|
pub fn run_converter(args : Array[String]) -> String raise {
  if args is ["-h" | "--help"] || args is [_, "-h" | "--help"] {
    return usage
  }
  guard args is [tool, mode, .. rest] &&
    tool
    is ("append"
    | "bibliography"
    | "consolidate"
    | "correct"
    | "pivot"
    | "recode"
    | "unpivot"
    | "children") &&
    mode is ("inspect" | "preview" | "convert") &&
    rest.length() % 2 == 0 else {
    fail(usage)
  }
  let paths : Array[String] = []
  let options : Map[String, String] = Map([])
  for i in 0..<(rest.length() / 2) {
    let key = rest[2 * i]
    let value = rest[2 * i + 1]
    guard !value.is_empty() && !value.has_prefix("--") else {
      fail("Missing option value")
    }
    if key == (if tool == "children" { "--json" } else { "--csv" }) {
      paths.push(resolve(value))
      continue
    }
    guard key is ("--plan" | "--out-dir") && !options.contains(key) else {
      fail("Unknown or duplicate option")
    }
    options[key] = resolve(value)
  }
  let multiple = tool == "append" && mode != "inspect"
  guard (if multiple {
      paths.length() >= 2 && paths.length() <= 8
    } else {
      paths.length() == 1
    }) &&
    options.contains("--plan") == (mode != "inspect") &&
    options.contains("--out-dir") == (mode == "convert") else {
    fail(usage)
  }
  let inputs : Array[Input] = []
  for path in paths {
    guard tool is ("pivot" | "append") ||
      path
      .to_lower()
      .has_suffix(if tool == "children" { ".json" } else { ".csv" }) else {
      fail("Choose a local file with the expected extension")
    }
    inputs.push({ name: basename(path), bytes: read_bounded(path, 32768), })
  }
  if mode == "inspect" && tool == "children" {
    return inspect_children(inputs[0].bytes).stringify(indent=2)
  }
  if mode == "inspect" {
    return inspect_csv(tool, inputs[0]).stringify(indent=2)
  }
  let plan = parse_plan(read_bounded(options["--plan"], 16384))
  let bundle = convert(tool, inputs, plan)
  if mode == "preview" {
    return bundle.preview.stringify(indent=2)
  }
  if bundle.files.is_empty() {
    let blockers : Array[String] = @json.from_json(
      object(bundle.preview)["blockers"],
    )
    fail(blockers.join("; "))
  }
  let out = options["--out-dir"]
  let receipt = conversion_receipt(tool, out, bundle)
  write_files(out, bundle.files)
  if tool is ("bibliography" | "unpivot") {
    receipt.stringify(indent=2)
  } else {
    receipt.stringify()
  }
}
