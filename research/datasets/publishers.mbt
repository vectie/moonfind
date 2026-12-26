///|
#derive(FromJson, ToJson)
priv struct Request {
  kind : String
  subject : String
  issuer : String
  topic : String
  terms : Array[String]
}

///|
priv struct Company {
  site : String
  english : String
}

///|
/// Only the exchange register may select a corporate origin. Derive both
/// native and English search names independently of the resident.
async fn company(cache : String, epoch : String, q : Request) -> Company {
  guard digits(q.issuer) && q.issuer.length() == 6 else {
    fail("Not a listed company")
  }
  let ticker = q.issuer +
    (if q.issuer.has_prefix("6") {
      ".SH"
    } else if q.issuer.has_prefix("9") {
      ".BJ"
    } else {
      ".SZ"
    })
  let api = "https://datacenter-web.eastmoney.com/api/data/v1/get"
  let raw = read_index(cache, epoch, api, ticker, async fn() {
    public_read([
      api +
      "?reportName=RPT_F10_BASIC_ORGINFO&columns=SECUCODE,SECURITY_NAME_ABBR,ORG_NAME_EN,ORG_WEB&pageSize=1&filter=%28SECUCODE%3D%22" +
      ticker +
      "%22%29",
    ])
  })
  guard @json.parse(raw)
    is {
      "result": {
        "data": [
          {
            "SECUCODE": String(code),
            "SECURITY_NAME_ABBR": String(name),
            "ORG_WEB": String(web),
            "ORG_NAME_EN": String(english),
            ..
          },
        ],
        ..
      },
      ..
    } &&
    code == ticker &&
    name == q.subject else {
    fail("No matching company")
  }
  let site = web
  .to_lower()
  .replace_all(old="https://", new="")
  .replace_all(old="http://", new="")
  .split("/")
  .to_array()[0].to_owned()
  guard hostname(site) else { fail("Invalid registered site") }
  { site, english, }
}

///|
fn hostname(host : String) -> Bool {
  let labels = host.split(".").to_array()
  host.length() <= 100 &&
  labels.length() >= 2 &&
  labels[labels.length() - 1].iter().all(c => c is ('a'..<='z')) &&
  labels
  .iter()
  .all(label => {
    label.length() is (1..<=63) &&
    label.iter().all(c => c is ('a'..<='z' | '0'..<='9' | '-'))
  })
}

///|
fn host_of(url : String) -> String {
  guard url.strip_prefix("https://") is Some(t) && t.find("/") is Some(i) else {
    return ""
  }
  let h = t[:i].to_owned()
  if hostname(h) &&
    url.length() <= 800 &&
    !url.contains("..") &&
    url
    .iter()
    .all(c => {
      c
      is ('a'..<='z'
      | 'A'..<='Z'
      | '0'..<='9'
      | '-'
      | '_'
      | '.'
      | ':'
      | '/'
      | '?'
      | '='
      | '&'
      | '%'
      | '~'
      | '+')
    }) {
    h
  } else {
    ""
  }
}

///|
fn allowed(kind : String, company : Company, url : String) -> Bool {
  let h = host_of(url)
  guard !h.is_empty() else { return false }
  match kind {
    "专利" =>
      (h == "patentimages.storage.googleapis.com" && url.has_suffix(".pdf")) ||
      (h == "finance.sina.com.cn" && url.contains(".shtml")) ||
      url.has_prefix("https://cj.sina.com.cn/articles/view/")
    "产品目录" => h == company.site
    "客户认证" =>
      h == company.site ||
      h.has_suffix(".gov.cn") ||
      h == "finance.sina.com.cn" ||
      url.has_prefix("https://cj.sina.com.cn/articles/view/")
    "环评" | "环保验收" | "排污许可" | "政府公开" =>
      h.has_suffix(".gov.cn")
    "招投标" =>
      h.has_suffix(".gov.cn") ||
      h.has_suffix(".edu.cn") ||
      h == "www.chinabidding.com" ||
      h == "www.chinabidding.cn"
    _ => false
  }
}

///|
fn public_ipv4(ip : String) -> Bool {
  guard ip.split(".").to_array() is [a, b, _, _] else { return false }
  let x = @string.parse_int(a) catch { _ => return false }
  let y = @string.parse_int(b) catch { _ => return false }
  x > 0 &&
  x < 224 &&
  x != 10 &&
  x != 127 &&
  !(x == 169 && y == 254) &&
  !(x == 172 && y >= 16 && y <= 31) &&
  !(x == 192 && y == 168) &&
  !(x == 100 && y >= 64 && y <= 127)
}

///|
/// Resolve once, pin that address for TLS and do not follow redirects.
/// The host comes from a public listing or search result, never a model-provided URL.
async fn site_read(
  url : String,
  layout~ : Bool = false,
  header_of? : String,
  published~ : Bool = false,
  hops~ : Int32 = 0,
) -> String {
  let host = host_of(url)
  guard !host.is_empty() else { fail("Not an HTTPS document") }
  let a = @socket.Addr::resolve(host, port=443, protocol=OnlyV4)
  let ip = a.to_string().split(":").to_array()[0].to_owned()
  guard public_ipv4(ip) else { fail("Non-public address") }
  let args = [
    "--globoff",
    "--resolve",
    host + ":443:" + ip,
    "--write-out",
    if published {
      "\n%{redirect_url}\n%{http_code}"
    } else {
      "\n%{http_code}"
    },
    url,
  ]
  if url.to_lower().has_suffix(".pdf") {
    return filing_text(url, pin=host + ":443:" + ip, layout~, header_of?)
  }
  let result = public_read(["--no-fail"] + args)
  let raw = if published && result.has_suffix("\n\n200") {
    result[:result.length() - 5].to_owned() + "\n200"
  } else if published &&
    hops < 3 &&
    ["301", "302", "303", "307", "308"].any(s => result.has_suffix("\n" + s)) {
    let lines = result.split("\n").to_array()
    let dest = lines[lines.length() - 2].to_owned()
    guard host_of(dest) == host && dest != url && !dest.contains("?") else {
      fail("Unconfirmed redirect")
    }
    return site_read(dest, layout~, published~, hops=hops + 1)
  } else {
    result
  }
  guard raw.strip_suffix("\n200") is Some(html) else {
    fail("HTTP " + raw[(raw.length() - 3).max(0):].to_owned())
  }
  guard ![
      "Just a moment...", "访问验证", "<title>安全验证", "<title>验证码",
    ].any(t => html.contains(t)) &&
    (
      html.contains("<html") ||
      html.contains("<HTML") ||
      html.contains("<body") ||
      (
        published &&
        (html.trim().has_prefix("{") || html.trim().has_prefix("[")) &&
        (@json.parse(html.to_owned()) catch { _ => Json::null() })
        is (Object(_) | Array(_))
      )
    ) else {
    fail("No readable document")
  }
  html.to_owned()
}

///|
fn unescape(s : String) -> String {
  let b = StringBuilder()
  for i, part in s.split("&#") {
    if i > 0 {
      if part.find(";") is Some(n) && n is (1..<=8) {
        let hex = part.has_prefix("x") || part.has_prefix("X")
        let v = @string.parse_int(
          part[if hex { 1 } else { 0 }:n],
          radix=if hex { 16 } else { 10 },
        ) catch {
          _ => -1
        }
        if v > 31 && v.to_char() is Some(c) {
          b.write_char(c)
          b.write_string(part[n + 1:].to_owned())
          continue
        }
      }
      b.write_string("&#")
    }
    b.write_string(part.to_owned())
  }
  b
  .to_string()
  .replace_all(old="&amp;", new="&")
  .replace_all(old="&nbsp;", new=" ")
}

///|
fn between(s : String, start : String, end : String) -> String {
  guard s.split_once(start) is Some((_, tail)) && tail.find(end) is Some(n) else {
    return ""
  }
  tail[:n].to_owned()
}

///|
fn clean_link(input : String) -> String {
  let link = input.replace_all(old="&amp;", new="&").split("#").to_array()[0].to_owned()
  let https = if link.has_prefix("http://") {
    "https://" + link[7:].to_owned()
  } else {
    link
  }
  https.split("?cref=").to_array()[0]
  .to_owned()
  .replace_all(old="?from=pcsearch", new="")
}

///|
/// Search snippets never enter the evidence set. Only candidate addresses
/// are retained. On a company site follow the site's own document links.
fn links(
  html : String,
  q : Request,
  co : Company,
  index : Bool,
) -> Array[String] {
  let found : Array[(Int32, String)] = []
  let seen = Set([])
  for chunk in html.split("<a ") {
    guard chunk.find(">") is Some(stop) else { continue }
    let tag = chunk[:stop].to_owned()
    let name = if index { "data-mdurl" } else { "href" }
    let double = between(tag, name + "=\"", "\"")
    let raw = if double.is_empty() {
      between(tag, name + "='", "'")
    } else {
      double
    }
    guard !raw.is_empty() && !raw.has_prefix("//") && !raw.has_prefix("#") else {
      continue
    }
    let link = clean_link(
      if !index && !raw.contains(":") {
        "https://" +
        co.site +
        (if raw.has_prefix("/") { "" } else { "/" }) +
        raw
      } else {
        raw
      },
    )
    guard allowed(q.kind, co, link) && !seen.contains(link) else { continue }
    let text = link.to_lower() +
      unescape(
        award_text(
          "<a>" + chunk[stop + 1:chunk.length().min(stop + 160)].to_owned(),
        ),
      )
    let hints = if q.kind == "产品目录" {
      [
        "产品", "工艺", "平台", "service", "product", "platform", "technology",
      ]
    } else if q.kind is ("环评" | "环保验收" | "排污许可") {
      [q.subject, "建设地点", "环境影响", "验收", "排污许可"]
    } else {
      [
        "认证", "验证", "客户", "资质", "荣誉", "质量", "quality", "certif",
        "honor", "news", "新闻", "奖",
      ]
    }
    let mut score = if link.has_suffix(".pdf") { 2 } else { 0 }
    if hints.any(w => text.contains(w)) {
      score += 3
    }
    for term in q.terms {
      if text.contains(term) {
        score += 4
      }
    }
    if index || score > 0 {
      seen.insert(link)
      found.push((score, link))
    }
  }
  found.sort_by((a, b) => b.0.compare(a.0))
  found.map(x => x.1)
}

///|
/// Follow direct public PDF links on the issuer's origin, never form
/// actions, JavaScript downloads or cross-site redirects.
fn supplements(
  html : String,
  parent : String,
  subject~ : String = "",
) -> Array[String] {
  let origin = "https://" + host_of(parent)
  let ranked = []
  let out = []
  guard parent.rev_find("/") is Some(pos) else { return [] }
  for chunk in without_comments(html).split("<a ").drop(1) {
    guard chunk.find(">") is Some(stop) else { continue }
    let tag = " " + chunk[:stop].to_owned()
    let double = between(tag, " href=\"", "\"")
    let href = if double.is_empty() {
      between(tag, " href='", "'")
    } else {
      double
    }
    let raw = href.strip_prefix("./").unwrap_or(href[:]).to_owned()
    guard raw.to_lower().has_suffix(".pdf") &&
      !raw.contains("?") &&
      !raw.contains("../") &&
      !raw.has_prefix("//") else {
      continue
    }
    let u = if raw.has_prefix("/") {
      origin + raw
    } else if raw.contains(":") {
      raw
    } else {
      parent[:pos + 1].to_owned() + raw
    }
    if host_of(u) == host_of(parent) {
      let label = chunk[:(stop + 100).min(chunk.length())]
      if !subject.is_empty() && label.contains(subject) {
        ranked.push(u)
      } else {
        out.push(u)
      }
    }
    if ranked.length() + out.length() >= 100 {
      break
    }
  }
  let selected = []
  for u in ranked + out {
    if !selected.contains(u) {
      selected.push(u)
    }
    if selected.length() == 2 {
      break
    }
  }
  selected
}
