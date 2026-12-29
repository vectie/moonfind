///|
/// Report-day metadata lacks a release time. Do not use a broker report
/// before the end of both its cover date and its publisher index date.
fn estimate(item : Json) -> Json? raise {
  guard item
    is {
      "publishDate": String(p),
      "infoCode": String(id),
      "stockCode": String(s),
      "orgCode": String(org),
      "title": String(title),
      "predictThisYearEps": String(a),
      "predictNextYearEps": String(b),
      ..
    } &&
    id.has_prefix("AP") &&
    id.length() >= 10 &&
    !org.is_empty() &&
    s.length() == 6 &&
    (s.has_prefix("00") || s.has_prefix("60")) &&
    !a.is_empty() &&
    !b.is_empty() else {
    return None
  }
  let published = clock(p)[:10].to_owned()
  let uploaded = id[2:6].to_owned() +
    "-" +
    id[6:8].to_owned() +
    "-" +
    id[8:10].to_owned()
  ignore(date(uploaded))
  let available = (if uploaded > published { uploaded } else { published }) +
    " 23:59:59"
  let code = s + (if s.has_prefix("60") { ".SH" } else { ".SZ" })
  let eps = @string.parse_double(a)
  let following = @string.parse_double(b)
  guard eps.is_finite() && following.is_finite() else { return None }
  Some({
    "id": id,
    "title": title,
    "org": org,
    "code": code,
    "day": published,
    "at": available,
    "eps": eps,
    "next": following,
  })
}

///|
fn accounts(item : Json, period : String) -> Json? raise {
  guard item
    is {
      "SECUCODE": String(s),
      "REPORTDATE": String(d),
      "SECURITY_TYPE": "A股",
      "EITIME": String(t),
      "UPDATE_DATE": String(u),
      "NOTICE_DATE": String(n),
      "TOTAL_OPERATE_INCOME": Number(revenue, ..),
      "PARENT_NETPROFIT": Number(profit, ..),
      "BASIC_EPS": Number(eps, ..),
      ..
    } &&
    (s.has_prefix("60") || s.has_prefix("00")) &&
    s.length() == 9 &&
    d[:10].to_owned() == period &&
    revenue > 0 else {
    return None
  }
  let mut last = clock(t)
  for stamp in [clock(n), clock(u)] {
    let safe = stamp[:10].to_owned() + " 23:59:59"
    if safe > last {
      last = safe
    }
  }
  Some({
    "code": s,
    "at": last,
    "period": period,
    "revenue": revenue,
    "profit": profit,
    "eps": eps,
  })
}

///|
async fn expectations(
  root : String,
  from : String,
  through : String,
  output : String,
) -> Unit {
  ignore(date(from))
  ignore(date(through))
  guard from[:4] == through[:4] else { fail("Split report years") }
  @fs.mkdir(root, recursive=true, allow_exist=true, permission=0o700)
  let annual = (@string.parse_int(through[:4].to_owned()) - 1).to_string() +
    "-12-31"
  let reports : Array[Json] = []
  let financials : Array[Json] = []
  let seen = Set([])
  let receipts : Array[Json] = []
  for source in ["analyst", "annual"] {
    let mut page = 1
    let mut pages = 1
    let mut count = 0
    let mut expected = 0
    while page <= pages {
      let url = if source == "analyst" {
        "https://reportapi.eastmoney.com/report/list?industryCode=*&pageSize=100&industry=*&rating=*&ratingChange=*&market=*&beginTime=" +
        from +
        "&endTime=" +
        through +
        "&pageNo=\{page}&qType=0&orgCode=&code=*&rcode=*"
      } else {
        "https://datacenter-web.eastmoney.com/api/data/v1/get?sortColumns=SECURITY_CODE&sortTypes=1&pageSize=500&pageNumber=\{page}&reportName=RPT_LICO_FN_CPD&columns=ALL&filter=(REPORTDATE%3D%27" +
        annual +
        "%27)&source=WEB&client=WEB"
      }
      let doc = pull(root, url)
      let (total, hits) = match doc {
        { "TotalPage": Number(n, ..), "hits": Number(m, ..), .. } =>
          (n.to_int(), m.to_int())
        { "result": { "pages": Number(n, ..), "count": Number(m, ..), .. }, .. } =>
          (n.to_int(), m.to_int())
        _ => fail("Invalid count")
      }
      if page == 1 {
        pages = total
        expected = hits
      }
      guard total == pages && hits == expected else {
        fail("Moving release pages")
      }
      let rows = entries(doc)
      count += rows.length()
      receipts.push({
        "url": url,
        "digest": digest(doc.stringify()),
        "rows": rows.length(),
      })
      for row in rows {
        if source == "annual" {
          if accounts(row, annual) is Some(x) {
            financials.push(x)
          }
        } else if estimate(row) is Some(r) &&
          r is { "id": String(id), .. } &&
          !seen.contains(id) {
          seen.insert(id)
          reports.push(r)
        }
      }
      page += 1
    }
    guard expected == count else { fail("Incomplete series") }
  }
  let archive : Json = {
    "from": from,
    "through": through,
    "pages": receipts,
    "reports": reports,
    "annual": financials,
  }
  save(output, archive.stringify())
}
