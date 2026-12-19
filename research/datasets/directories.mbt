///|
/// A procurement excerpt may contain a named contact's private phone.
/// Keep numbers such as application IDs and equipment quantities intact.
fn redact_numbers(text : String) -> String {
  let out = StringBuilder()
  let mut i = 0
  while i < text.length() {
    if i + 11 <= text.length() &&
      text[i] == 49 &&
      text[i + 1] >= 51 &&
      text[i + 1] <= 57 &&
      (i == 0 || text[i - 1] < 48 || text[i - 1] > 57) &&
      (i + 11 == text.length() || text[i + 11] < 48 || text[i + 11] > 57) &&
      text[i:i + 11].iter().all(c => c is ('0'..<='9')) {
      out.write_string("[电话略]")
      i += 11
    } else {
      out.write_string(text[i:i + 1].to_owned())
      i += 1
    }
  }
  out.to_string()
}

///|
fn directory_urls(
  raw : String,
  q : Request,
  co : Company,
) -> Array[String] raise {
  let urls = []
  match @json.parse(raw) {
    { "code": 0, "data": { "list": Array(items), .. }, .. } =>
      for item in items {
        if item is { "url": String(u), "title": String(title), .. } &&
          award_text("<span>" + title + "</span>").contains(q.subject) {
          let link = clean_link(u)
          if allowed(q.kind, co, link) && !urls.contains(link) {
            urls.push(link)
          }
        }
      }
    { "code": 200, "data": { "records": Array(records), .. }, .. } =>
      for row in records {
        if row is { "url": String(path), "title": String(title), .. } &&
          title.contains(q.subject) &&
          path.has_prefix("/information/deal/html/a/") {
          let link = "https://www.ggzy.gov.cn" + path
          if allowed(q.kind, co, link) {
            urls.push(link)
          }
        }
      }
    _ => fail("Public index unavailable")
  }
  urls
}

///|
async fn directory(
  cache : String,
  epoch : String,
  co : Company,
  q : Request,
) -> (String, String, String, Array[String]) {
  let tender = q.kind == "招投标"
  let api = if tender {
    "https://www.ggzy.gov.cn/information/pubTradingInfo/getTradList"
  } else {
    "https://search.sina.com.cn/api/news"
  }
  let key = if tender {
    q.subject
  } else {
    q.subject + (if q.kind == "专利" { " 专利" } else { " 客户认证" })
  }
  let raw = read_index(cache, epoch, api, key, async fn() {
    let value = if tender {
      let year = @string.parse_int(epoch[:4])
      let month = @string.parse_int(epoch[5:7])
      let begin = if month == 12 {
        year.to_string() + "-02-01"
      } else {
        (year - 1).to_string() + "-12-01"
      }
      public_read([
        api,
        "-d",
        "DEAL_CLASSIFY=01&DEAL_STAGE=0101&DEAL_TIME=06&TIMEBEGIN=" +
        begin +
        "&TIMEEND=" +
        epoch +
        "&PAGENUMBER=1",
        "--data-urlencode",
        "FINDTXT=" + key,
      ])
    } else {
      public_read([api, "-G", "--data-urlencode", "q=" + key])
    }
    ignore(directory_urls(value, q, co))
    value
  })
  (api, digest(raw), key, directory_urls(raw, q, co))
}

///|
/// Share a low-rate lane across residents. A challenge or unrecognized
/// response pauses this provider for the batch. Other publishers and
/// stored material remain available.
async fn search_page(
  cache : String,
  epoch : String,
  index : String,
  query : String,
) -> String {
  let stop = cache + "/hold-" + epoch
  let lock = @fs.open(
    cache + "/search.lock",
    mode=ReadWrite,
    create_mode=OpenOrCreate,
    permission=0o600,
  )
  defer lock.close()
  for i in 0..<32 {
    guard !@fs.exists(stop) else { fail("Index paused") }
    if lock.try_lock(Exclusive) {
      let html = public_read([index, "-G", "--data-urlencode", "q=" + query]) catch {
        _ => ""
      }
      if !html.contains("360搜索") {
        @fs.write_file(stop, "Index unavailable\n", permission=0o600)
        fail("Index paused")
      }
      @async.sleep(5000)
      return html
    }
    @async.sleep(500 + i * 10)
  }
  fail("Index busy")
}
