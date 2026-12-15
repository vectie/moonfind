///|
fn sha(body : String) -> String {
  @crypto.bytes_to_hex_string(@crypto.sha256(@utf8.encode(body)))
}

///|
async fn fetch(url : String) -> String {
  let r = @shell.Cmd("curl", [
    "--disable", "--proto", "=https", "--fail", "--silent", "--compressed", "--connect-timeout",
    "5", "--max-time", "16", "--max-filesize", "2500000", "--user-agent", "MoonFind/0.1 (+https://github.com/vectie/moonfind)",
    url,
  ]).output(max_output_bytes=3000000)
  r.check()
  r.stdout()
}

///|
fn epoch(day : Int32, clock : Int32) -> Int64 raise {
  @time.PlainDateTime::of(
    day / 10000,
    day / 100 % 100,
    day % 100,
    hour=clock / 10000,
    minute=clock / 100 % 100,
    second=clock % 100,
  ).to_unix_second() -
  28800L
}

///|
fn stamp(data : Json) -> Int64 raise {
  guard data is { "date": Number(day, ..), "time": Number(t, ..), .. } else {
    fail("Missing exchange timestamp")
  }
  epoch(day.to_int(), t.to_int())
}

///|
const SSE = "https://yunhq.sse.com.cn:32042/v1/"

///|
fn session(unix : Int64) -> Bool {
  let sh = unix + 28800L
  let weekday = (sh / 86400L + 4L) % 7L
  let minute = sh % 86400L / 60L
  weekday >= 1L &&
  weekday <= 5L &&
  ((minute >= 570L && minute < 690L) || (minute >= 780L && minute < 900L))
}

///|
fn depth(raw : Json, bid : Bool) -> (Double, Double) raise {
  let rows : Array[Double] = @json.from_json(raw)
  guard rows.length() == 10 else { fail("Incomplete five-level book") }
  let mut total = 0.0
  for i in 0..<5 {
    let j = i * 2
    guard rows[j] > 0.0 &&
      rows[j + 1] > 0.0 &&
      (
        i == 0 ||
        (if bid { rows[j - 2] > rows[j] } else { rows[j - 2] < rows[j] })
      ) else {
      fail("Invalid book")
    }
    total += rows[j + 1]
  }
  (rows[0], total)
}

///|
fn totals(
  chain : Json,
  symbol : String,
  series : String,
) -> (Double, Double) raise {
  guard chain is { "total": Number(n, ..), "list": Array(items), .. } &&
    n.to_int() == items.length() else {
    fail("Incomplete option chain")
  }
  let mut call = 0.0
  let mut put = 0.0
  let seen = Set([])
  for item in items {
    guard item is [String(code), _, _, _, _, Number(lots, ..)] &&
      !seen.contains(code) &&
      lots >= 0 else {
      fail("Invalid option volume")
    }
    seen.insert(code)
    if code.has_prefix(symbol + "C" + series + "M") {
      call += lots
    }
    if code.has_prefix(symbol + "P" + series + "M") {
      put += lots
    }
  }
  guard call + put > 0.0 else { fail("No standard front-month volume") }
  (call, put)
}

///|
async fn sample(symbol : String, month : String) -> Json {
  let series = month[2:].to_owned()
  let chain_url = SSE +
    "sho/list/tstyle/" +
    symbol +
    "_" +
    month[4:].to_owned() +
    "?select=contractid,last,chg_rate,presetpx,exepx,volume&order=contractid,ase"
  let stock_url = SSE + "sh1/snap/" + symbol + "?select=code,last,bid,ask"
  let a = fetch(chain_url)
  let b = fetch(stock_url)
  let received = @async.now() / 1000L + 1L
  let chain = @json.parse(a)
  let book = @json.parse(b)
  let op = stamp(chain)
  let tick = stamp(book)
  guard book is { "snap": [String(code), Number(price, ..), bids, asks], .. } &&
    code == symbol &&
    price > 0 &&
    session(op) &&
    session(tick) &&
    (received - op).abs() <= 60L &&
    (received - tick).abs() <= 60L &&
    (tick - op).abs() <= 12L else {
    fail("Stale exchange quote")
  }
  let (bid, buy) = depth(bids, true)
  let (ask, sell) = depth(asks, false)
  guard bid < ask else { fail("Crossed book") }
  let (call, put) = totals(chain, symbol, series)
  let avail = if received >= tick && received >= op {
    received
  } else if tick > op {
    tick + 1L
  } else {
    op + 1L
  }
  {
    "symbol": symbol,
    "month": month,
    "options_at": op.to_int(),
    "book_at": tick.to_int(),
    "available": avail.to_int(),
    "bid": bid,
    "ask": ask,
    "buy": buy,
    "sell": sell,
    "call": call,
    "put": put,
    "chain": chain_url,
    "depth": stock_url,
    "digest": sha(a + "\n" + b),
  }
}

///|
async fn capture(root : String) -> Json {
  let data = @json.parse(
    fetch(SSE + "sho/list/exchange/stockexpire?select=stockid,expiremonth"),
  )
  guard data is { "list": Array(months), .. } else {
    fail("Missing expirations")
  }
  let samples : Array[Json] = []
  for code in ["510050", "510500"] {
    let mut first = 999999
    for row in months {
      if row is [String(c), Number(n, ..)] && c == code && n.to_int() < first {
        first = n.to_int()
      }
    }
    guard first != 999999 else { fail("Missing underlying") }
    samples.push(sample(code, first.to_string()))
  }
  let packet : Json = { "schema": "moonfind.depth.v1", "samples": samples }
  let body = packet.stringify()
  let path = root + "/" + sha(body) + ".json"
  if !@fs.exists(path) {
    @fs.write_file(path, body, create_mode=CreateNew, permission=0o600)
  }
  packet
}

///|
pub async fn pulse(root : String, times : String) -> Unit {
  let n = @string.parse_int(times)
  guard n is (1..<=240) else { fail("Expected 1 to 240 observations") }
  @fs.mkdir(root, recursive=true, allow_exist=true, permission=0o700)
  for i in 0..<n {
    if i > 0 {
      @async.sleep(60000)
    }
    let data = capture(root) catch {
      e =>
        if n == 1 {
          raise e
        } else {
          println("unavailable")
          continue
        }
    }
    println(data.stringify())
  }
}
