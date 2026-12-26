///|
/// This is the production dispatcher source. Both arms link the same
/// explore() implementation. The IO broker alone can dereference a job.
#derive(FromJson, ToJson, Eq)
priv struct HostDriver {
  code : Array[String]
  tests : Array[(Array[String], Array[String], Array[Int32], Array[Int32])]
}

///|
fn shipped_driver() -> HostDriver {
  let source =
    #|fn drive(stage : String, rows : Array[String], words : Array[String], state : Array[Int]) -> Array[Int] {
    #|  if stage == "search" {
    #|    return [for i,s in rows if state[i] == -1 && words.contains(s) => i]
    #|  }
    #|  explore(stage, rows, words).map(p => p.0)
    #|}
  { code: source.split("\n").map(s => s.to_owned()).to_array(), tests: [], }
}

///|
async fn driver_dispatch(
  dir : String,
  stage : String,
  rows : Array[String],
  words : Array[String],
  state : Array[Int32],
) -> Array[Int32] {
  guard rows.length() == state.length() else { fail("job state length") }
  if rows.is_empty() {
    return []
  }
  let arg = Json((stage, rows, words, state)).stringify()
  if arg.length() > 22000 && rows.length() > 1 && stage != "search" {
    let mid = rows.length() / 2
    let a = driver_dispatch(
      dir,
      stage,
      rows[:mid].to_owned(),
      words,
      state[:mid].to_owned(),
    )
    let b = driver_dispatch(
      dir,
      stage,
      rows[mid:].to_owned(),
      words,
      state[mid:].to_owned(),
    )
    return a + b.map(i => i + mid)
  }
  guard arg.length() <= 34000 else { fail("Host job too large") }
  let raw = reader_cmd(
    dir,
    "moonrun",
    [
      "--policy", "policy.json", "_build/wasm-gc/debug/build/method.wasm", arg, "host",
    ],
    3000,
  )
  let ids : Array[Int32] = @json.from_json(@json.parse(raw))
  let taken = Set([])
  for i in ids {
    guard i >= 0 &&
      i < rows.length() &&
      !taken.contains(i) &&
      (stage != "search" || state[i] == -1) else {
      fail(
        "调度错误 \{stage} 索引越界、重复或已执行 i=\{i} 共\{rows.length()}个任务",
      )
    }
    taken.insert(i)
  }
  ids
}

///|
async fn driver_build(
  dir : String,
  engine : ResearchMethod,
  driver : HostDriver,
) -> Unit {
  let code = driver.code.join("\n")
  guard code.contains("fn drive(") &&
    code.length() is (50..<=10000) &&
    ![
      "@", "#", "extern", "import ", "fn main", "fn explore", "test ", "println",
      "!!", "\u0000",
    ].any(s => code.contains(s)) &&
    (
      driver == shipped_driver() ||
      (
        driver.tests.length() is (2..<=12) &&
        driver.tests.any(t => !t.3.is_empty()) &&
        driver.tests.any(t => t.2.contains(-1) && t.2.any(n => n >= 0))
      )
    ) else {
    fail(
      "需纯 MoonBit drive 和至少两个调度测试，含非空结果和部分工作已完成的状态",
    )
  }
  method_build(dir, engine, driver=code)
  for (rows, words, state, expect) in driver.tests {
    guard !rows.is_empty() &&
      rows.length() <= 30 &&
      words.length() <= 6 &&
      Json((rows, words, state)).stringify().length() < 2500 else {
      fail("调度用例过大或缺少任务")
    }
    guard state.length() == rows.length() &&
      state.iter().all(n => n >= -1) &&
      state.filter(n => n >= 0).length() < 6 else {
      fail(
        "用例不满足外层循环的调用条件，不能以已用尽预算的队列测试下一次调度",
      )
    }
    let ids = driver_dispatch(dir, "search", rows, words, state)
    guard ids == expect else {
      fail(
        "调度自测 \{Json((rows,words,state)).stringify()} 期望 \{Json(expect).stringify()} 实得 \{Json(ids).stringify()}",
      )
    }
  }
  // The developer's tests cannot waive the broker contract.
  let rows = ["样本甲", "样本乙"]
  guard driver_dispatch(dir, "search", rows, rows, [0, 5]).is_empty() else {
    fail("重复执行")
  }
  for stage in ["index", "text"] {
    ignore(driver_dispatch(dir, stage, rows, rows, [1, 0]))
  }
}

///|
async fn driver_version(base : String, id : String) -> HostDriver {
  guard is_digest(id) else { fail("Invalid host revision") }
  let raw = @fs.read_file(base + "/versions/" + id + ".json").text()
  guard digest(raw) == id else { fail("Changed host revision") }
  @json.from_json(@json.parse(raw))
}

///|
fn driver_id(pg : HostDriver) -> String {
  digest(Json(pg).stringify())
}
