///|
/// The model supplies one pure selector. Only the broker sees actual URLs,
/// downloads pages or copies evidence. No generated build files or commands.
fn reader_source(program : Collector) -> String raise {
  let code = program.code.join("\n")
  guard code.length() is (30..<=14000) && code.contains("fn collect(") else {
    fail("Return a complete MoonBit fn collect(...)")
  }
  for
    token in [
      "@", "#", "extern", "import ", "test ", "fn main", "println", "!!", "\u0000",
    ] {
    if code.contains(token) {
      fail("Forbidden in a pure selector: " + token)
    }
  }
  code
}

///|
fn reader_suite(
  tests : Array[CollectorCase],
  windows~ : Bool = false,
) -> String raise {
  guard tests.length() is (2..<=64) &&
    tests.any(t => t.expect.is_empty()) &&
    tests.any(t => t.expect.length() >= 2) else {
    fail("Include both positive and negative HTML tests")
  }
  let suite = StringBuilder()
  for i, t in tests {
    guard t.html.length() is (4..<=800) &&
      t.html.contains("<") &&
      t.expect.length() <= 350 else {
      fail("Invalid HTML test")
    }
    let lines = reader_rows(
      unescape(award_text(without_comments(t.html), spaces=true)),
    )
    // In document mode one example represents one physical window, even
    // when it contains a line break in a table or an OCR result.
    let rows = if windows && !lines.is_empty() {
      [lines.join("\n")]
    } else {
      lines
    }
    if windows && !t.expect.is_empty() && !rows.any(s => s.contains(t.expect)) {
      fail(
        "sample \{i}: positive expect must be a literal substring of the input window",
      )
    }
    let check = if t.expect.is_empty() {
      "assert_true(ids.is_empty())"
    } else {
      "assert_true(ids.any(i => rows[i].contains(" +
      Json(t.expect).stringify() +
      ")))"
    }
    suite.write_string(
      (
        $|///|
        $|test "sample \{i}" {
        $|  let rows : Array[String] = \{Json(rows).stringify()}
        $|  let ids = collect(rows, [], false, 2)
        $|  \{check}
        $|}
        $|
      ),
    )
  }
  suite.to_string()
}

///|
async fn put_reader(dir : String, name : String, data : String) -> Unit {
  @fs.mkdir(dir, recursive=true, allow_exist=true, permission=0o700)
  @fs.write_file(dir + "/" + name, data, permission=0o600)
}

///|
fn reader_failure(log : String) -> String {
  let start = log
    .find("Error:")
    .unwrap_or(
      log.find("[moonfind/reader] test").unwrap_or((log.length() - 1400).max(0)),
    )
  log[start:(start + 1600).min(log.length())].to_owned()
}

///|
async fn reader_cmd(
  dir : String,
  bin : String,
  args : Array[String],
  limit : Int32,
) -> String {
  let result = @shell.Cmd(bin, args, cwd=dir).output(
    timeout_ms=limit,
    max_output_bytes=40000,
  )
  if result.exit_code() != 0 {
    fail(
      reader_failure(result.stderr() + result.stdout()).replace_all(
        old=dir,
        new=".",
      ),
    )
  }
  result.stdout()
}

///|
async fn write_reader_module(dir : String, program : Collector) -> Unit {
  let code = reader_source(program)
  let tests = reader_suite(program.tests, windows=code.contains("fn audit("))
  put_reader(dir, "moon.mod", "name = \"moonfind/reader\"\n")
  put_reader(
    dir,
    "moon.pkg",
    (
      $|import { "moonbitlang/core/env", "moonbitlang/core/json" }
      $|pkgtype(kind: "executable")
    ),
  )
  put_reader(dir, "policy.json", "{}")
  put_reader(dir, "collect.mbt", code)
  put_reader(dir, "collect_wbtest.mbt", tests)
  put_reader(
    dir,
    "main.mbt",
    (
      $|///|
      $|fn main {
      $|  let (rows, terms, links, depth) : (Array[String], Array[String], Bool, Int) =
      $|    @json.from_json(@json.parse(@env.args()[1])) catch { _ => abort("bad input") }
      $|  println(Json(collect(rows, terms, links, depth)).stringify())
      $|}
    ),
  )
}

///|
async fn build_reader(dir : String, program : Collector) -> Unit {
  write_reader_module(dir, program)
  ignore(
    reader_cmd(
      dir,
      "moon",
      ["test", "--target", "wasm-gc", "--wasm-policy", "policy.json"],
      18000,
    ),
  )
  ignore(
    reader_cmd(dir, "moon", ["build", "--target", "wasm-gc", "--debug"], 18000),
  )
}

///|
async fn select_indices(
  dir : String,
  items : Array[String],
  terms : Array[String],
  links : Bool,
  depth : Int32,
  limit~ : Int32 = 12,
) -> Array[Int32] {
  let indices = []
  let mut start = 0
  while start < items.length() {
    let mut end = start
    let mut size = 0
    while end < items.length() && size < 26000 {
      size += Json(items[end]).stringify().length()
      end += 1
    }
    let arg = Json((items[start:end].to_owned(), terms, links, depth)).stringify()
    let text = reader_cmd(
      dir,
      "moonrun",
      ["--policy", "policy.json", "_build/wasm-gc/debug/build/reader.wasm", arg],
      2400,
    )
    let ids : Array[Int32] = @json.from_json(@json.parse(text))
    for i in ids {
      guard i >= 0 && i < end - start else {
        fail("Index outside original page")
      }
      if !indices.contains(start + i) && indices.length() < limit {
        indices.push(start + i)
      }
    }
    start = end
  }
  indices
}
