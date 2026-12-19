# MoonFind dataset registry

## Reverse lookup by supplier locality

```sh
moon run cmd/dataset --target native -- "$STORE" collect-awards 2026-01-01 2026-12-19 1 刻蚀机 刻蚀系统 算电协同 数据中心供配电
moon run cmd/dataset --target native -- "$STORE" "$VERSION" suppliers 北京市昌平区
moon run cmd/dataset --target native -- "$STORE" reviewed-awards 2026-12-19 "$CARDS"
```

Use the version returned by the relevant collection. The [GGZY](https://www.ggzy.gov.cn/) adapter makes one national government procurement results query (0202) per title term for a selected page, then checks identity and publication date on each unique detail page. One to eight terms, pages 1–50, 420 ms between requests, captured responses cached by query and URL. A network error fails the run. Missing supplier pairs and unrecognized layouts appear as unsupported IDs. Save the coverage report alongside the digest. New collection dates or a fresh store allow a new fetch.

The read method accepts an explicit Chinese administrative prefix such as 北京市昌平区. It compares the paired supplier address exclusively and keeps one observation per project and supplier, newest first. This is conservative for multi-lot awards and for project numbers reused by different owners. Results are notices, with no assurance of signed contract, payment or completeness. Missing amounts remain unknown. The search does not classify industries.

The [example cards](https://github.com/vectie/moonbird/blob/main/docs/changping-awards-20261219.json) are normalized, manually reviewed single-award transcriptions from [CCGP](https://www.ccgp.gov.cn/). The reviewed interface binds the hash to the canonical card. The suppliers interface hashes the fetched page. Both support locality lookup. Keep raw captures private.

A registry is a trusted private directory. The native [datasets package](../research/datasets) admits named, dated collections of source excerpts. A collection declares a scope and versioned interfaces. Each interface owns one record kind, a stable name, an adapter revision and an HTTPS path prefix. The host owns jurisdiction checks and access permissions. MoonFind validates identifiers, URL boundaries, publication dates, duplicate IDs and URLs, and source digest format. It indexes up to 2,000 records from 32 interfaces per version.

## Use from any checkout

Run from MoonFind. A Changping research station already publishes datasets in its daily `datasets` folder. Use the version from the day's `public-catalog.json` for the complete capture. A separate `moonfind-catalog.json` describes the procurement subset.

```sh
moon run cmd/dataset --target native -- "$STORE" list
moon run cmd/dataset --target native -- "$STORE" publish "$SOURCE_JSON"
moon run cmd/dataset --target native -- "$STORE" "$VERSION" catalog
moon run cmd/dataset --target native -- "$STORE" "$VERSION" lookup D5827765
moon run cmd/dataset --target native -- "$STORE" "$VERSION" search notices '温泉文化节 对账' 5
moon run cmd/dataset --target native -- "$STORE" "$VERSION" changes "$OLDER_VERSION"
```

Publication is a local immutable write. Import requires the exact `moonfind.dataset.v1` object defined in [catalog.mbt](../research/datasets/catalog.mbt). The lowercase SHA-256 of its typed JSON identifies the snapshot. Reordered records and new adapter revisions get different identities. The input digest supplied for each record refers to its underlying page, not the excerpt. Import verifies structure and internal identity only. It cannot authenticate an external publisher.

Lookup, list, comparison and search are offline. Search accepts a registered interface or `*`, at most 64 distinct space-separated terms and a limit from 1 to 100. Literal matches score three for a title and one for an excerpt. Ties use publication date descending and ID ascending. Each query scans the bounded dataset. Listing revalidates all stored snapshots. Compare only equivalent captures of the same collection, coverage and interface revisions. A missing row can mean that an item aged off a rolling index.

Only a trusted host may connect an approved interface to a transport with `Feed::capture`. Never construct that transport from an imported descriptor. A cache hit verifies the page digest. A frozen miss fails before calling the transport. No credentials or executable definitions are serialized. Keep raw pages private and give downstream readers the smallest reviewed collection required. Resident queries cannot select arbitrary endpoints or mutate datasets.
