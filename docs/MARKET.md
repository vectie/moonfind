# Public market observations

Build with `moon build --target native cmd/main`. Use a private cache separate from any frozen research run. The commands use HTTPS through curl. No model, broker, paid data key or browser session is required.

```sh
M="$PWD/_build/native/debug/build/cmd/main/main.exe"
mkdir -p "$CACHE"
for feed in bank auto sales; do "$M" releases "$CACHE" "$feed" || exit 1; done
"$M" pulse "$CACHE/single-session" 14
# Optional foreground collector, stop with Ctrl-C.
"$M" market-follow "$CACHE"
```

## Release calendar

[HKEXnews](https://www1.hkexnews.hk/search/titlesearch.xhtml?lang=en) supplies the published minute. Resolve current security keys and query English disclosure pages by quarter from January 2024. Split truncated quarters by month and reject any incomplete month. Closed periods are cached. A current-period refresh reports additions and changes against the last successful catalog. Use a new cache to check for historical revisions.

- `bank` selects announcement PDFs for 01398. `auto` selects 01211.
- `sales` selects production, sales volume and delivery announcements by English title for 00175, 02015 and 02333, separate from the first two issuers. This is a small sector sample. No sales figures or sentiment are inferred.
- `industry` separately tries the [NBS release index](https://www.stats.gov.cn/sj/zxfbhjd/) and article PubDate metadata. Partial archives and browser challenges fail closed. It is outside the scheduled feeds.

Each successful run atomically replaces SOURCE.json with a `moonfind.events.v1` catalog. Each event records a link, channel, original minute, Unix seconds and digest of the metadata. The digest does not attest PDF contents. A removed URL, duplicate, malformed timestamp or partial page must be investigated before using the next catalog. Freeze a copy per study. These are historical records currently visible on the exchange, with possible revision and survivor bias.

## Observed quotes

The [SSE options](https://www.sse.com.cn/assortment/options/price/) and cash quote endpoints on yunhq.sse.com.cn provide short-lived observations. For 510050 and 510500, resolve the nearest listed expiry and total the standard call and put contract volumes. Pair with best bid and ask and total sizes over five levels. Reject missing, crossed, stale or asynchronous quotes. A `moonfind.depth.v1` file contains both symbols and is named by SHA-256. Availability is at least the later exchange time and receipt time rounded up. Keep the entire packet and both source times. These point samples cannot reconstruct a historical order book.

`pulse` makes 1–240 attempts spaced by 60 seconds plus I/O. Use a fresh directory per day. `market-follow` refreshes three calendars every six hours and samples on weekday Shanghai sessions 09:30–11:30 and 13:00–15:00 under depth-YYYYMMDD. It checks quote freshness even on holidays. Feed failures are logged and skipped, never filled with zeros. Freeze a completed directory for review. The collector installs no background service. Store raw files outside Git and check source terms before redistribution.

## Mainland main-board earnings

Run `moonfind earnings DIRECTORY YYYY-MM-DD` for a completed quarter end. [Eastmoney guidance](https://data.eastmoney.com/bbsj/202512/yjyg.html), [preliminary reports](https://data.eastmoney.com/bbsj/202512/yjkb.html) and [financial reports](https://data.eastmoney.com/bbsj/202512/yjbb.html) are queried separately by reporting period in stable order. Only ordinary A shares with both the Shanghai or Shenzhen main-board label and a compatible exchange-qualified code are admitted. Explicit risk-board labels and depositary receipts are excluded.

Pair a single guidance record for attributable net profit with the same issuer's reported value. Require numerical bounds, a prior-year comparator, and an earlier guidance date than both the notice and the data-entry date. Exclude duplicates, preliminary reports, subsequent edits and disclosures dated today. EITIME is a source ingestion field, never a publication clock. Preserve day precision. The downstream user must wait until a later trading date. The midpoint is an analytical proxy for management guidance. No analyst consensus is supplied.

The result is a content-addressed `moonfind.earnings.v1` packet with source URLs, page hashes, paired observations and counts of exclusions. It describes current historical records. A refreshed source can change, so freeze the original file before evaluating a hypothesis. A new archive may contain few usable earlier periods after later revisions. Do not recover missing observations by disabling the chronology filter.
