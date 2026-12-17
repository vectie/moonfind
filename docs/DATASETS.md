# MoonFind dataset registry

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
