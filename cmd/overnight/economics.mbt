///|
/// Truncate every source separately before assembling the development file.
/// The prior index already contains the original titles and 1st PDF batch.
async fn economic_index(
  base : String,
  added : String,
  forecasts : String,
  output : String,
) -> Unit {
  guard @json.parse(@fs.read_file(base).text())
    is {
      "events": old,
      "summary": { "first": String(first), "last": String(end), .. },
      ..
    } &&
    @json.parse(@fs.read_file(added).text()) is { "events": incoming, .. } &&
    @json.parse(@fs.read_file(forecasts).text())
    is {
      "from": String(from),
      "through": String(through),
      "reports": Array(research),
      "annual": Array(annual),
      ..
    } &&
    through >= end &&
    from <= first else {
    fail("Incomplete reference archive")
  }
  let events : Array[Event] = @json.from_json(old)
  let extra : Array[Event] = @json.from_json(incoming)
  let notices : Map[String, Event] = Map([])
  let bodies = Set([])
  for e in events {
    if e.source == "filing" {
      notices[e.id] = e
    }
    if e.source == "body" {
      bodies.insert(e.id)
    }
  }
  let mut n = 0
  for e in extra {
    // A filing released in the evening can be indexed on the next date.
    // A shorter index must not acquire that PDF through the larger archive.
    if e.available[:10].to_owned() > end ||
      (end < through && !notices.contains(e.id)) {
      continue
    }
    guard e.source == "body" &&
      notices.get(e.id) is Some(parent) &&
      parent.codes == e.codes &&
      parent.published == e.published &&
      parent.available == e.available &&
      e.link == article_url(e.id) &&
      !bodies.contains(e.id) else {
      fail("Unmatched PDF")
    }
    events.push(e)
    bodies.insert(e.id)
    n += 1
  }
  fn visible(x : Json) -> Bool {
    x is { "at": String(t), .. } && t.length() == 19 && t[:10].to_owned() <= end
  }
  let reports = research.filter(visible)
  let balance = annual.filter(visible)
  let data : Json = {
    "summary": {
      "first": first,
      "last": end,
      "from": from,
      "bodies": bodies.length(),
      "extra": n,
      "reports": reports.length(),
      "annual": balance.length(),
    },
    "events": events,
    "reports": reports,
    "annual": balance,
  }
  save(output, data.stringify())
}

///|
async fn economic_search(
  index : String,
  requests : String,
  through : String,
) -> Json {
  guard @json.parse(@fs.read_file(index).text())
    is {
      "summary": { "last": String(end), .. },
      "reports": Array(records),
      "events": items,
      ..
    } &&
    end == through &&
    @json.parse(@fs.read_file(requests).text()) is Array(queries) else {
    fail("Missing development search")
  }
  let events : Array[Event] = @json.from_json(items)
  guard events.all(e => {
      e.published <= e.available && e.available[:10].to_owned() <= through
    }) &&
    records.all(r => {
      r is { "at": String(t), .. } && t[:10].to_owned() <= through
    }) else {
    fail("Late evidence")
  }
  let result : Array[Json] = []
  for row in queries {
    guard row is { "by": who, "request": q, .. } else { fail("Bad query") }
    let terms = words(q, "product") + words(q, "body")
    let evidence = impact_lookup(events, q, audit=true)
    let analyst = records.filter(r => {
      r is { "title": String(s), .. } && terms.any(t => s.contains(t))
    })
    result.push({
      "by": who,
      "request": q,
      "evidence": evidence,
      "research_matches": analyst.length(),
      "examples": analyst[:analyst.length().min(3)].to_owned(),
    })
  }
  { "through": through, "results": result }
}
