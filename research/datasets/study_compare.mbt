///|
/// Match independently extracted records only here. A shared model with a
/// different device name is a discrepancy. Similar totals cannot bridge it.
fn equipment_label(name : String) -> String {
  let s = source_fold(name)
  if s.length() % 2 == 0 && s[:s.length() / 2] == s[s.length() / 2:] {
    s[:s.length() / 2].to_owned()
  } else {
    s
  }
}

///|
fn match_equipment(name : String, field : String) -> String? {
  if equipment_label(name) == equipment_label(field) {
    return Some("同名")
  }
  let suffix = name.split(" ").last().unwrap().to_owned()
  if suffix.length() >= 3 &&
    suffix.iter().any(c => c is ('a'..<='z' | 'A'..<='Z')) &&
    suffix.iter().any(c => c == '-' || c is ('0'..<='9')) &&
    field.split(" ").last().unwrap().to_owned().to_lower() == suffix.to_lower() {
    Some("名称有差异")
  } else {
    None
  }
}

///|
fn compare_readings(prior : Json, plan : StudyPlan, observed : Json) -> Json {
  guard prior
    is {
      "plan": { "project": String(project), .. },
      "table": { "rows": Array(items), "source": source, .. },
      ..
    } &&
    source_fold(project) == source_fold(plan.project) &&
    observed is { "observations": Array(readings), .. } else {
    return Json::null()
  }
  let result : Array[Json] = []
  let linked = Set([])
  let mut exact = 0
  let mut amounts = 0
  let mut names = 0
  let mut missing = 0
  for index, item in items {
    guard item
      is {
        "name": String(name),
        "count": Number(quantity, ..),
        "section": String(group),
        "page": Number(page, ..),
        ..
      } else {
      continue
    }
    let design = []
    let actual = []
    let mut label = "未列同型号"
    for n, r in readings {
      guard r
        is {
          "kind": String(kind),
          "field": String(field),
          "value": String(value),
          ..
        } &&
        kind is ("设备实装" | "设备计划") &&
        match_equipment(name, field) is Some(similarity) else {
        continue
      }
      if kind == "设备实装" {
        actual.push(n)
        continue
      }
      design.push(n)
      linked.insert(n)
      let proposed = @string.parse_int(
        value.strip_prefix("+").unwrap_or(value[:]),
      ) catch {
        _ => -1
      }
      label = if design.length() > 1 {
        "多条待核"
      } else if similarity != "同名" {
        similarity
      } else if proposed != quantity.to_int() {
        "数量有差异"
      } else {
        "名称数量一致"
      }
    }
    match label {
      "名称数量一致" => exact += 1
      "数量有差异" => amounts += 1
      "名称有差异" => names += 1
      _ => missing += 1
    }
    result.push({
      "index": index,
      "section": group,
      "name": name,
      "budget": quantity,
      "page": page,
      "design": design,
      "actual": actual,
      "comparison": label,
    })
  }
  let other = [
    for n, r in readings if r is { "kind": "设备计划", .. } &&
    !linked.contains(n) => n
  ]
  {
    "budgetSource": source,
    "items": result,
    "other": other,
    "equal": exact,
    "quantities": amounts,
    "names": names,
    "unresolved": missing,
  }
}

///|
/// Measure on independent readings. Only evidence types and raw pages with
/// omissions go back to the author, never the reference fields or answers.
#derive(ToJson)
priv struct ReadingScore {
  references : Int32
  covered : Array[Int32]
  exactFields : Array[Int32]
  missing : Array[String]
  documents : Array[Int32]
}

///|
async fn apply_reading(
  tmp : String,
  facts : Array[Json],
  pages : Array[Material],
) -> ReadingScore {
  let gaps : Map[String, Int32] = Map([])
  let docs : Map[Int32, Int32] = Map([])
  if facts.is_empty() {
    return {
      references: 0,
      covered: [],
      exactFields: [],
      missing: [],
      documents: [],
    }
  }
  let spans = read_batch(tmp, pages.map(p => study_lines(p.text)))
  let targeted = []
  let found = []
  let precise = []
  for i, f in facts {
    guard f
      is {
        "doc": Number(doc, ..),
        "start": Number(a, ..),
        "end": Number(b, ..),
        "value": String(value),
        "field": String(field),
        ..
      } &&
      doc >= 0 &&
      doc < pages.length().to_double() else {
      continue
    }
    targeted.push(i)
    let relevant = spans[doc.to_int()].filter(x => {
      x.0 <= a.to_int() && x.1 >= b.to_int()
    })
    if !relevant.is_empty() {
      found.push(i)
    }
    if relevant.any(x => {
        source_fold(x.3) == source_fold(field) &&
        x.4.trim_start(chars="+") == value.trim_start(chars="+")
      }) {
      precise.push(i)
    } else {
      let k = if f is { "kind": String(tag), .. } { tag } else { "其他" }
      gaps[k] = gaps.get(k).unwrap_or(0) + 1
      let d = doc.to_int()
      docs[d] = docs.get(d).unwrap_or(0) + 1
    }
  }
  let documents = docs.keys().to_array()
  documents.sort_by((a, b) => docs[b] - docs[a])
  {
    references: targeted.length(),
    covered: found,
    exactFields: precise,
    missing: [
      for k, n in gaps => k + " " + n.to_string()
    ],
    documents,
  }
}
