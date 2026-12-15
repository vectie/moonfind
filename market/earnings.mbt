///|
/// Both the exchange classification and the security code must agree.
/// Exclude depositary receipts even when their prefix matches a stock.
fn board(code : String, venue : String, kind : String) -> Bool {
  guard code.length() == 9 &&
    kind == "A股" &&
    code[:6].iter().all(c => c is ('0'..<='9')) else {
    return false
  }
  let p = code[:3].to_owned()
  if venue == "上交所主板" && code.has_suffix(".SH") {
    p is ("600" | "601" | "603" | "605")
  } else {
    venue == "深交所主板" &&
    code.has_suffix(".SZ") &&
    (p is ("000" | "002" | "003" | "004") || (p == "001" && code[3] >= '2')) &&
    code != "000000.SZ"
  }
}

///|
fn civil(s : String) -> String raise {
  guard s.length() >= 10 && s[4:5] == "-"[:] && s[7:8] == "-"[:] else {
    fail("Missing disclosure date")
  }
  ignore(@time.PlainDateTime::of(num(s[:4]), num(s[5:7]), num(s[8:10])))
  s[:10].to_owned()
}

///|
async fn filings(
  period : String,
  kind : String,
  evidence : Array[Json],
) -> Array[Json] {
  let base = "SECUCODE,SECURITY_CODE,NOTICE_DATE,TRADE_MARKET,SECURITY_TYPE,"
  let (table, field, fields, extra) = match kind {
    "guidance" =>
      (
        "RPT_PUBLIC_OP_NEWPREDICT", "REPORT_DATE", "PREDICT_FINANCE_CODE,PREDICT_FINANCE,PREDICT_AMT_LOWER,PREDICT_AMT_UPPER,PREYEAR_SAME_PERIOD,IS_LATEST",
        "(PREDICT_FINANCE_CODE=004)",
      )
    "flash" => ("RPT_FCI_PERFORMANCEE", "REPORT_DATE", "UPDATE_DATE", "")
    _ =>
      (
        "RPT_LICO_FN_CPD", "REPORTDATE", "UPDATE_DATE,EITIME,PARENT_NETPROFIT", "",
      )
  }
  let filter = "(\{field}='\{period}')(SECURITY_TYPE_CODE=058001001)(TRADE_MARKET_CODE in (069001001001,069001002001))" +
    extra
  let url = "https://datacenter-web.eastmoney.com/api/data/v1/get?reportName=" +
    table +
    "&columns=" +
    base +
    field +
    "," +
    fields +
    "&filter=" +
    filter.replace_all(old=" ", new="%20").replace_all(old="'", new="%27") +
    "&pageSize=500&sortColumns=SECURITY_CODE,NOTICE_DATE&sortTypes=1,1&source=WEB&pageNumber="
  let rows = []
  let mut wanted = -1
  let mut last = ""
  for page in 1..<41 {
    @async.sleep(400)
    let link = url + page.to_string()
    let body = fetch(link) catch {
      _ => {
        @async.sleep(1800)
        fetch(link) catch {
          _ => fail("Could not read " + table + " page " + page.to_string())
        }
      }
    }
    guard @json.parse(body, reject_duplicate_keys=true)
      is {
        "success": true,
        "result": {
          "data": Array(items),
          "count": Number(total, ..),
          "pages": Number(pages, ..),
          ..
        },
        ..
      } &&
      (wanted == -1 || wanted == total.to_int()) &&
      pages.to_int() == (total.to_int() + 499) / 500 &&
      !items.is_empty() &&
      (items.length() == 500 || page == pages.to_int()) else {
      fail("Incomplete " + table + " page " + page.to_string())
    }
    wanted = total.to_int()
    evidence.push({ "url": link, "sha256": sha(body) })
    for item in items {
      guard item
        is {
          "SECUCODE": String(code),
          "SECURITY_CODE": String(ticker),
          "TRADE_MARKET": String(venue),
          "SECURITY_TYPE": String(t),
          "NOTICE_DATE": String(d),
          ..
        } &&
        item is Object(obj) &&
        obj.get(field) is Some(String(p)) &&
        civil(p) == period &&
        board(code, venue, t) &&
        code[:6] == ticker[:] &&
        code + d >= last else {
        fail("Unexpected market, period or order in " + table)
      }
      last = code + d
      if kind == "guidance" {
        guard item
          is {
            "PREDICT_FINANCE_CODE": "004",
            "PREDICT_FINANCE": "归属于上市公司股东的净利润",
            ..
          } else {
          fail("Wrong profit measure")
        }
      }
      rows.push(item)
    }
    if page == pages.to_int() {
      guard rows.length() == wanted else { fail("Missing pages") }
      return rows
    }
  }
  fail("Unexpected number of filing pages")
}

///|
fn by_code(rows : Array[Json]) -> Map[String, Array[Json]] raise {
  let out : Map[String, Array[Json]] = Map([])
  for row in rows {
    guard row is { "SECUCODE": String(s), .. } else { fail("No issuer") }
    if !out.contains(s) {
      out[s] = []
    }
    out[s].push(row)
  }
  out
}

///|
fn match_filings(
  guidance : Array[Json],
  flash : Array[Json],
  actual : Array[Json],
  today : String,
) -> Json raise {
  let g = by_code(guidance)
  let f = by_code(flash)
  let a = by_code(actual)
  let kept : Array[Json] = []
  let excluded : Map[String, Int32] = Map([])
  fn reject(reason : String) -> Unit {
    excluded[reason] = excluded.get(reason).unwrap_or(0) + 1
  }
  let keys = g.keys().collect()
  keys.sort()
  for code in keys {
    guard g[code] is [guide] &&
      guide
      is {
        "IS_LATEST": "T",
        "NOTICE_DATE": String(issued),
        "PREDICT_AMT_LOWER": Number(low, ..),
        "PREDICT_AMT_UPPER": Number(high, ..),
        "PREYEAR_SAME_PERIOD": Number(prior, ..),
        ..
      } &&
      low <= high else {
      reject("ambiguous_guidance")
      continue
    }
    guard a.get(code) is Some([report]) &&
      report
      is {
        "NOTICE_DATE": String(ann),
        "UPDATE_DATE": String(updated),
        "EITIME": String(entered),
        "PARENT_NETPROFIT": Number(profit, ..),
        ..
      } else {
      reject("missing_or_duplicate_result")
      continue
    }
    let day = civil(ann)
    if civil(issued) >= day || civil(issued) >= civil(entered) || day >= today {
      reject("chronology")
      continue
    }
    if civil(updated) > day || civil(entered) > day {
      reject("late_revision")
      continue
    }
    if f.contains(code) {
      reject("flash")
      continue
    }
    kept.push({
      "symbol": code,
      "issued": civil(issued),
      "announced": day,
      "low": low,
      "high": high,
      "prior": prior,
      "actual": profit,
    })
  }
  { "pairs": kept, "excluded": excluded, "issuers": keys.length() }
}

///|
/// Retrieve a complete period for Shanghai and Shenzhen main-board A shares.
/// Bind the matching rules, page identifiers and source hashes to one snapshot.
pub async fn earnings(root : String, period : String) -> String {
  let now = @time.PlainDateTime::from_unix_second(
    @async.now() / 1000L + 28800L,
    0,
    @time.utc_offset,
  )
  let iso = iso(now.year(), now.month(), now.day())
  let today = iso[:4].to_owned() +
    "-" +
    iso[4:6].to_owned() +
    "-" +
    iso[6:].to_owned()
  guard civil(period) == period &&
    period[5:].to_owned() is ("03-31" | "06-30" | "09-30" | "12-31") &&
    period < today else {
    fail("Expected past quarter end")
  }
  let evidence = []
  let g = filings(period, "guidance", evidence)
  let f = filings(period, "flash", evidence)
  let a = filings(period, "actual", evidence)
  let result = match_filings(g, f, a, today)
  guard result is { "pairs": Array(pairs), "excluded": counts, .. } else {
    fail("Missing cohort")
  }
  guard !pairs.is_empty() else {
    fail("No matched filings " + counts.stringify())
  }
  let packet : Json = {
    "schema": "moonfind.earnings.v1",
    "period": period,
    "as_of": today,
    "precision": "day",
    "pages": evidence,
    "cohort": result,
  }
  let body = packet.stringify()
  @fs.mkdir(root, recursive=true, allow_exist=true, permission=0o700)
  let path = root + "/" + period + "-" + sha(body) + ".json"
  if !@fs.exists(path) {
    @fs.write_file(path, body, create_mode=CreateNew, permission=0o600)
  } else if @fs.read_file(path).text() != body {
    fail("Modified disclosure snapshot")
  }
  let done : Json = {
    "file": path,
    "pairs": pairs.length(),
    "pages": evidence.length(),
  }
  done.stringify()
}
