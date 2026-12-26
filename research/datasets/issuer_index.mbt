///|
/// A second index for missing issuer titles. The two portals may serve
/// copies of one report. Origin is the reporting issuer, not the portal.
fn issuer_rows(
  raw : String,
  code : String,
  title : String,
) -> Array[Filing] raise {
  guard @json.parse(raw) is { "data": { "list": Array(rows), .. }, .. } else {
    fail("Invalid issuer index")
  }
  let files = []
  for row in rows {
    guard row
      is {
        "art_code": String(article),
        "codes": Array(codes),
        "notice_date": String(stamp),
        "title": String(name),
        ..
      } &&
      name.contains(title) &&
      !name.contains("摘要") &&
      !(title == "年度报告" && name.contains("半年度")) &&
      !name.contains("英文") &&
      !name.contains("提示性") &&
      article.strip_prefix("AN") is Some(id) &&
      digits(id.to_owned()) &&
      stamp.length() >= 10 &&
      valid_date(stamp[:10].to_owned()) else {
      continue
    }
    for c in codes {
      if c is { "stock_code": String(n), "short_name": String(issuer), .. } &&
        n.length() == 6 &&
        digits(n) &&
        (code.is_empty() || n == code) {
        files.push(Filing::{
          code: n,
          issuer,
          title: name,
          preview: "",
          path: "H2_" + article + "_1.pdf",
          date: stamp[:10].to_owned(),
        })
        break
      }
    }
  }
  files
}

///|
async fn alternate_index(
  cache : String,
  epoch : String,
  code : String,
  form : String,
  offline : Bool,
) -> (String, String, Array[Filing]) {
  guard digits(code) && code.length() == 6 else {
    fail("Expected six-digit issuer")
  }
  let feed : Feed = {
    name: "eastmoney",
    kind: "index",
    revision: "v1",
    prefix: "https://np-anotice-stock.eastmoney.com/api/security/",
  }
  let url = feed.prefix + "ann"
  let dated = form.length() >= 7 &&
    digits(form[:4].to_owned()) &&
    form[4:5] == "年"
  let title = if dated && !form.contains("年度报告") {
    form[5:].to_owned()
  } else {
    form
  }
  let window = if dated {
    let year = @string.parse_int(form[:4])
    if form[5:] == "年度报告" {
      let y = year + 1
      "&begin_time=\{y}-01-01&end_time=\{y}-05-31"
    } else if form[5:] == "半年度报告" {
      "&begin_time=\{year}-07-01&end_time=\{year}-09-30"
    } else {
      "&begin_time=\{year}-01-01&end_time=\{year}-12-31"
    }
  } else {
    ""
  }
  let params = "sr=-1&page_size=200&page_index=1&ann_type=A&stock_list=" +
    code +
    window
  let data = shared_capture(
    feed,
    cache,
    url + "/" + epoch + "/" + digest(params),
    offline,
    async fn(_) {
      let raw = public_read([url, "-G", "-d", params])
      ignore(issuer_rows(raw, code, title))
      raw
    },
  )
  (url, digest(data), issuer_rows(data, code, title))
}
