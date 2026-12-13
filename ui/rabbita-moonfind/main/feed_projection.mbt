///|
fn FeedNode::all(self : FeedNode, tag : String) -> Array[FeedNode] {
  let full = if self.expanded.has_prefix(atom_uri) {
    atom_uri + tag
  } else {
    tag
  }
  self.children.filter(c => c.expanded == full)
}

///|
fn FeedNode::one(self : FeedNode, tag : String) -> FeedNode? raise {
  let nodes = self.all(tag)
  guard nodes.length() <= 1 else {
    fail(
      "Duplicate " + tag + " field at XML line " + self.line.to_string() + ".",
    )
  }
  nodes.get(0)
}

///|
fn FeedNode::unmapped(self : FeedNode, tags : Array[String]) -> Json {
  let known = if self.expanded.has_prefix(atom_uri) {
    tags.map(tag => atom_uri + tag)
  } else {
    tags
  }
  Json([ for c in self.children if !known.contains(c.expanded) => c.tag ])
}

///|
fn FeedNode::leaf(self : FeedNode) -> String raise {
  guard self.children.is_empty() else {
    if self.expanded.has_prefix(atom_uri) {
      fail(
        "Nested markup in projected " +
        self.tag +
        " is unsupported; use text or escaped HTML.",
      )
    }
    fail(
      "Use escaped markup or CDATA inside " +
      self.tag +
      " at XML line " +
      self.line.to_string() +
      ".",
    )
  }
  self.text
}

///|
fn FeedNode::value(self : FeedNode, tag : String) -> Json raise {
  if self.one(tag) is Some(node) {
    Json(node.leaf())
  } else {
    @json.null
  }
}

///|
fn FeedNode::construct(self : FeedNode, tag : String) -> (Json, Json) raise {
  guard self.one(tag) is Some(node) else { return (@json.null, @json.null) }
  let kind = match node.attrs.get("type") {
    Some(k) if k != "" => k
    _ => "text"
  }
  guard kind == "text" || kind == "html" else {
    fail(
      "Projected " +
      tag +
      " supports text or escaped html; XHTML stays unsupported.",
    )
  }
  (Json(node.leaf()), Json(kind))
}

///|
fn FeedNode::people(self : FeedNode, role : String) -> Json raise {
  let result : Array[Json] = []
  for person in self.all(role) {
    result.push({
      "name": person.value("name"),
      "uri": person.value("uri"),
      "email": person.value("email"),
    })
  }
  Json(result)
}

///|
fn FeedNode::links(self : FeedNode) -> Json {
  let result : Array[Json] = []
  for node in self.all("link") {
    let a = node.attrs
    result.push({
      "href": opt_attr(a, "href"),
      "rel": a.get("rel").unwrap_or("alternate"),
      "type": opt_attr(a, "type"),
      "hreflang": opt_attr(a, "hreflang"),
      "title": opt_attr(a, "title"),
      "length": opt_attr(a, "length"),
    })
  }
  Json(result)
}

///|
fn atom_capture(
  name : String,
  hex : String,
  captured_at : String,
) -> Json raise {
  validate_filename(name, "\\.(atom|xml)$", ".atom or .xml")
  let root = feed_root(hex, true)
  guard root.expanded == atom_uri + "feed" else {
    fail(
      "Choose an Atom 1.0 feed in the http://www.w3.org/2005/Atom namespace.",
    )
  }
  let (title, kind) = root.construct("title")
  let (subtitle, subtype) = root.construct("subtitle")
  let feed : Json = {
    "id": root.value("id"),
    "title": title,
    "title_type": kind,
    "updated": root.value("updated"),
    "subtitle": if subtitle is Null {
      @json.null
    } else {
      Json::object({ "type": subtype, "value": subtitle })
    },
    "authors": root.people("author"),
    "links": root.links(),
  }
  let entries = root.all("entry")
  guard entries.length() <= 128 else {
    fail("Import at most 128 Atom entries.")
  }
  let items : Array[Json] = []
  for index, entry in entries {
    let (heading, heading_type) = entry.construct("title")
    let (summary, summary_type) = entry.construct("summary")
    let categories : Array[Json] = []
    for category in entry.all("category") {
      let attrs = category.attrs
      categories.push({
        "term": opt_attr(attrs, "term"),
        "scheme": opt_attr(attrs, "scheme"),
        "label": opt_attr(attrs, "label"),
      })
    }
    items.push({
      "source_item": index + 1,
      "source_line": entry.line,
      "id": entry.value("id"),
      "title": heading,
      "title_type": heading_type,
      "updated": entry.value("updated"),
      "published": entry.value("published"),
      "summary": summary,
      "summary_type": summary_type,
      "authors": entry.people("author"),
      "contributors": entry.people("contributor"),
      "links": entry.links(),
      "categories": Json(categories),
      "unprojected_elements": entry.unmapped([
        "id", "title", "updated", "published", "summary", "author", "contributor",
        "link", "category",
      ]),
    })
  }
  let capture : Json = {
    "contract_id": "moonfind.local-atom-capture.v1",
    "original_name": name,
    "original_capture_time": captured_at,
    "boundary": "Local supplied Atom metadata and summary text; not authenticated, fetched articles or verified full text. URLs and HTML are inert strings. Dates and relative links retain supplied spelling. Entry authors remain entry-local; feed authors are separate. Content and extensions remain in original XML.",
    "feed": feed,
    "unprojected_feed_elements": root.unmapped([
      "id", "title", "updated", "subtitle", "author", "link", "entry",
    ]),
    "items": Json(items),
  }
  source_pair(
    name,
    captured_at,
    hex,
    ".txt",
    "User-selected Atom 1.0 feed: " +
    name +
    "; exact original XML bytes retained as inert text",
    capture.stringify(indent=2),
    ".items.json",
    "Structured local Atom entries from " +
    name +
    "; original entry and XML line locators; supplied metadata and summaries only",
    "Structured Atom capture exceeds 32 KiB; choose a smaller feed.",
  )
}

///|
fn rss_capture(name : String, hex : String, captured_at : String) -> Json raise {
  validate_filename(name, "\\.(rss|xml)$", ".rss or .xml")
  let root = feed_root(hex, false)
  guard root.tag == "rss" && root.attrs.get("version") == Some("2.0") else {
    fail(
      "Only unnamespaced RSS version 2.0 is supported; Atom and RDF feeds are not supported.",
    )
  }
  guard root.children is [channel] &&
    channel.tag == "channel" &&
    web_trim(root.text).is_empty() else {
    fail("RSS must contain one channel.")
  }
  guard web_trim(channel.text).is_empty() else {
    fail("Unexpected text between channel fields.")
  }
  let feed : Map[String, Json] = Map([])
  for key in ["title", "link", "description", "pubDate", "lastBuildDate"] {
    feed[key] = channel.value(key)
    if key is ("title" | "link" | "description") && feed[key] is Null {
      fail("RSS channel is missing " + key + ".")
    }
  }
  let items = channel.all("item")
  guard items.length() <= 128 else { fail("Import at most 128 RSS items.") }
  let records : Array[Json] = []
  for index, item in items {
    guard web_trim(item.text).is_empty() else {
      fail("Unexpected text between item fields.")
    }
    let title = item.value("title")
    let description = item.value("description")
    if title is Null && description is Null {
      fail(
        "RSS item " + (index + 1).to_string() + " needs a title or description.",
      )
    }
    let permalink = if item.one("guid") is Some(guid) {
      let token = guid.attrs.get("isPermaLink").unwrap_or("true")
      guard token == "true" || token == "false" else {
        fail("guid isPermaLink must be true or false.")
      }
      Json(token)
    } else {
      @json.null
    }
    let categories : Array[Json] = []
    for category in item.all("category") {
      categories.push({
        "value": category.leaf(),
        "domain": opt_attr(category.attrs, "domain"),
      })
    }
    let source : Json = if item.one("source") is Some(src) {
      guard src.attrs.get("url") is Some(url) else {
        fail("RSS source field needs its url attribute.")
      }
      { "title": src.leaf(), "url": url }
    } else {
      @json.null
    }
    let enclosure : Json = if item.one("enclosure") is Some(enc) {
      guard web_trim(enc.leaf()).is_empty() &&
        enc.attrs.get("url") is Some(url) &&
        enc.attrs.get("length") is Some(len) &&
        enc.attrs.get("type") is Some(kind) else {
        fail("RSS enclosure needs url, length and type attributes and no text.")
      }
      { "url": url, "length": len, "type": kind }
    } else {
      @json.null
    }
    records.push({
      "source_item": index + 1,
      "source_line": item.line,
      "title": title,
      "link": item.value("link"),
      "description": description,
      "pubDate": item.value("pubDate"),
      "author": item.value("author"),
      "guid": item.value("guid"),
      "guid_is_permalink": permalink,
      "categories": Json(categories),
      "comments": item.value("comments"),
      "source": source,
      "enclosure": enclosure,
      "unprojected_elements": item.unmapped([
        "title", "link", "description", "pubDate", "author", "guid", "category",
        "comments", "source", "enclosure",
      ]),
    })
  }
  let capture : Json = {
    "contract_id": "moonfind.local-rss-capture.v1",
    "original_name": name,
    "original_capture_time": captured_at,
    "boundary": "Local supplied RSS metadata and description text; not authenticated, fetched articles or verified full text. URLs and HTML are inert strings. Dates retain supplied spelling without validation or timezone conversion. Missing fields are null. Extensions are not projected; inspect the original.",
    "feed": Json(feed),
    "unprojected_channel_elements": channel.unmapped([
      "title", "link", "description", "pubDate", "lastBuildDate", "item",
    ]),
    "items": Json(records),
  }
  source_pair(
    name,
    captured_at,
    hex,
    ".txt",
    "User-selected RSS 2.0 feed: " +
    name +
    "; exact original XML bytes retained as inert text",
    capture.stringify(indent=2),
    ".items.json",
    "Structured local RSS items from " +
    name +
    "; original item and XML line locators; supplied metadata and descriptions only",
    "Structured RSS capture exceeds 32 KiB; choose a smaller feed.",
  )
}
