///|
/// Bibliographic access does not imply full-text clearance.
#derive(ToJson, FromJson)
priv struct Hit {
  key : String
  source : String
  title : String
  summary : String
  url : String
  published : String
  revision : String
  access : String
}

///|
fn hash(text : String) -> String {
  @crypto.bytes_to_hex_string(@crypto.sha256(@utf8.encode(text)))
}

///|
fn clean(s : String) -> String {
  s
  .trim()
  .to_owned()
  .replace_all(old="\n", new=" ")
  .replace_all(old="\r", new=" ")
  .replace_all(old="\t", new=" ")
}

///|
fn get(s : Json, key : String) -> String {
  if s is Object(fields) && fields.get(key) is Some(String(v)) {
    clean(v)
  } else {
    ""
  }
}

///|
fn link(s : String) -> Bool {
  s.has_prefix("https://") &&
  s.length() > 8 &&
  !s[8:].has_prefix("/") &&
  !s.contains("@") &&
  !s.contains("\\") &&
  !s.iter().any(c => c.to_int() <= 32) &&
  s.length() < 1800
}

///|
fn record(
  source : String,
  title : String,
  url : String,
  date : String,
  rev : String,
  access : String,
) -> Hit {
  let prefix = "https://doi.org/10.48550/arxiv."
  let key = if url.has_prefix(prefix) {
    "arxiv:" + url[prefix.length():].to_owned()
  } else {
    url
  }
  {
    key,
    source,
    title: clean(title),
    summary: "",
    url,
    published: date,
    revision: rev,
    access,
  }
}

///|
fn metadata(source : String, response : Json, zh : Bool) -> Array[Hit] raise {
  let hits = []
  match (source, response) {
    ("datacite", { "data": Array(rows), .. }) =>
      for row in rows {
        guard row is { "attributes": attrs, .. } &&
          attrs is { "titles": Array(names), .. } &&
          !names.is_empty() else {
          continue
        }
        let doi = get(attrs, "doi").to_lower()
        if doi.has_prefix("10.") {
          hits.push(
            record(
              source,
              get(names[0], "title"),
              "https://doi.org/" + doi,
              get(attrs, "published"),
              get(attrs, "updated"),
              "metadata",
            ),
          )
        }
      }
    ("wiki", { "query": { "search": Array(rows), .. }, .. }) =>
      for row in rows {
        let name = get(row, "title")
        let title = @arxiv.encode_query_component(name)
        let lang = if zh { "zh" } else { "en" }
        hits.push(
          record(
            source,
            name,
            "https://" + lang + ".wikipedia.org/wiki/" + title,
            "",
            get(row, "timestamp"),
            "free-page",
          ),
        )
      }
    ("crossref", { "message": { "items": Array(rows), .. }, .. }) =>
      for row in rows {
        guard row is { "title": Array(t), .. } &&
          !t.is_empty() &&
          t[0] is String(name) else {
          continue
        }
        hits.push(
          record(
            source,
            name,
            "https://doi.org/" + get(row, "DOI").to_lower(),
            "",
            "",
            "metadata",
          ),
        )
      }
    ("openalex", { "results": Array(rows), .. }) =>
      for row in rows {
        guard row
          is { "open_access": { "is_oa": true, "oa_url": String(url), .. }, .. } &&
          link(url) else {
          continue
        }
        hits.push(
          record(
            source,
            get(row, "title"),
            url,
            get(row, "publication_date"),
            get(row, "updated_date"),
            "reported-oa",
          ),
        )
      }
    _ => fail("unexpected response")
  }
  hits
}

///|
fn tag(s : String, name : String) -> String {
  let start = "<" + name + ">"
  guard s.find(start) is Some(i) else { return "" }
  let rest = s[i + start.length():]
  guard rest.find("</" + name + ">") is Some(j) else { return "" }
  rest[:j]
  .to_owned()
  .replace_all(old="&amp;", new="&")
  .replace_all(old="&quot;", new="\"")
}

///|
fn parse(source : String, body : String, zh : Bool) -> Array[Hit] raise {
  let hits : Array[Hit] = []
  if source == "arxiv" {
    if body.contains("<opensearch:totalResults>0</opensearch:totalResults>") {
      return []
    }
    for p in @arxiv.decode_atom_feed(body, 0) {
      guard !p.paper_id.contains("api/errors") else {
        fail("arXiv rejected query")
      }
      hits.push({
        key: "arxiv:" + p.paper_id.to_lower(),
        source,
        title: p.title,
        summary: p.abstract_text,
        url: p.abs_url,
        published: p.published_at,
        revision: p.updated_at,
        access: "free-paper",
      })
    }
  } else if source == "news" {
    guard body.contains("<rss") && body.contains("</rss>") else {
      fail("invalid RSS")
    }
    for i, item in body.split("<item>").collect() {
      if i == 0 {
        continue
      }
      let block = item.to_owned()
      let url = tag(block, "link")
      if url.has_prefix("https://news.google.com/") && hits.length() < 20 {
        hits.push(
          record(
            source,
            tag(block, "title"),
            url,
            tag(block, "pubDate"),
            tag(block, "pubDate"),
            "index-only",
          ),
        )
      }
    }
  } else {
    hits.append(metadata(source, @json.parse(body), zh))
  }
  hits.filter(h => link(h.url) && !h.title.is_blank() && h.title.length() <= 480)
}

///|
fn endpoint(
  source : String,
  query : String,
  recent~ : Bool = false,
) -> String raise {
  let plain = query.strip_prefix("q-fin:").unwrap_or(query[:]).to_owned()
  let q = @arxiv.encode_query_component(plain)
  let zh = chinese(plain)
  match source {
    "arxiv" => {
      let words = plain
        .split(" ")
        .filter(w => !w.is_blank())
        .map(w => "all:\"" + w.to_owned().replace_all(old="\"", new="") + "\"")
        .join(" AND ")
      let expr = if plain == query { words } else { "cat:q-fin.* AND " + words }
      "https://export.arxiv.org/api/query?search_query=" +
      @arxiv.encode_query_component(expr) +
      "&start=0&max_results=40&sortBy=" +
      (if recent {
        "lastUpdatedDate&sortOrder=descending"
      } else {
        "relevance"
      })
    }
    "datacite" =>
      "https://api.datacite.org/dois?query=" +
      q +
      "&page%5Bsize%5D=24" +
      (if recent { "&sort=-updated" } else { "" })
    "wiki" =>
      "https://" +
      (if zh { "zh" } else { "en" }) +
      ".wikipedia.org/w/api.php?action=query&format=json&list=search&srlimit=15&srsearch=" +
      q
    "news" =>
      "https://news.google.com/rss/search?q=" +
      q +
      (if zh {
        "&hl=zh-CN&gl=CN&ceid=CN:zh-Hans"
      } else {
        "&hl=en-US&gl=US&ceid=US:en"
      })
    "openalex" =>
      "https://api.openalex.org/works?filter=open_access.is_oa:true&per_page=20&search=" +
      q
    "crossref" =>
      "https://api.crossref.org/works?query.bibliographic=" +
      q +
      "&rows=20&select=DOI,title"
    _ => fail("unknown provider")
  }
}

///|
async fn fetch(source : String, query : String, recent : Bool) -> Array[Hit] {
  if source == "deepseek" {
    return search_deepseek(query)
  }
  let url = endpoint(source, query, recent~)
  let r = @shell.Cmd("curl", [
    "--disable", "--proto", "=https", "--compressed", "--fail", "--silent", "--show-error",
    "--connect-timeout", "6", "--max-time", "18", "--max-filesize", "3145728", "--user-agent",
    "MoonFind/0.1 (+https://github.com/vectie/moonfind)", url,
  ]).output(max_output_bytes=3400000)
  r.check()
  parse(source, r.stdout(), url.has_prefix("https://zh."))
}
