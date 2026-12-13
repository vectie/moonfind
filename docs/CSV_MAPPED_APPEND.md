# Append explicitly mapped local CSV datasets

For MoonFind source intake (MOONFIND-UC02), combine separate survey batches into
one evidence table. This is append, not join or unpivot: each original data row
appears exactly once, even if respondent IDs and values repeat across sources.

Run from the repository root with MoonBit and Node 22.13 or newer.

```
moon -C ui/rabbita-moonfind run converters -- append inspect --csv fixtures/append-east.csv
moon -C ui/rabbita-moonfind run converters -- append inspect --csv fixtures/append-west.csv
moon -C ui/rabbita-moonfind run converters -- append preview --csv fixtures/append-east.csv --csv fixtures/append-west.csv --plan fixtures/append-plan.json
moon -C ui/rabbita-moonfind run converters -- append convert --csv fixtures/append-east.csv --csv fixtures/append-west.csv --plan fixtures/append-plan.json --out-dir /path/to/new-append-bundle
```

Inspect both inputs first. The plan lists output column names and one source
entry per `--csv` argument, in exactly that order. Each source's `mapping` is an
array of exact original header names, aligned with the output column array.
Every output column must be mapped explicitly for every source. There is no
inferred match, missing-column padding, duplicate mapping or implicit coercion.
The IDs must be unique. Supply actual origin, capture time, restrictions and
`access: "permitted"` only when authorized. These declarations are not verified.
The example fixtures are synthetic and must not be treated as research evidence.

Preview the entire candidate table before conversion. Output starts with
`source_id` and `source_record`, then your chosen output columns. The logical
record number counts the header as 1 and does not count embedded newlines as new
records. Rows stay in input order, then original record order. Duplicate IDs,
blank values, Unicode, newlines and formula-looking strings are preserved.

In the ordinary MoonFind brief studio, choose **Import CSV table** and select
`appended.csv`. Inspect the columns, search `west` in the source ID column,
select matching rows and download a selected CSV extract. Keep both provenance
columns selected if the extracted rows must remain traceable. Source IDs resolve
through `provenance.json` to original filenames, digests, origins, capture times,
restrictions and exact mapping. Its row map resolves each output logical record
to its original retained file and record. The bundle includes every original
byte as `source-1.csv`, `source-2.csv`, etc., plus a digest manifest. Include these
files with the brief when distributing derived evidence: importing appended.csv
alone does not automatically import or enforce this sidecar provenance.

The full original files retain unused columns and private data. This is not a
redaction tool. CSV quoting does not neutralize formulas in spreadsheet apps.
MoonFind treats cells as text. Do not open untrusted CSV in a formula-executing
spreadsheet without its own safe-import controls. Conversion refuses an existing
output directory or symlink and does not modify the input files.

## Bounds and qualification

- 2–8 datasets, each 1–32,768 bytes of strict UTF-8 CSV, 1–32 source columns,
  at most 512 source data records. Duplicate/blank/normalized-ambiguous headers
  and ragged rows are refused by the shared parser.
- Plan up to 16,384 bytes. 1–30 mapped columns plus two reserved provenance
  columns. 512 combined output records. Appended CSV and provenance each at
  most 32,768 bytes. A no-data result refuses. Output expansion refuses rather
  than truncates. Reduce source datasets explicitly if a bound is reached.
- Input basename <=512 characters, source ID/capture text <=80, origin and
  restriction text <=2,000, output header <=512. Exact metadata keys required.

## Verification

Run `moon -C ui/rabbita-moonfind test --target js` from the repository root.
The workflow test runs the MoonBit CLI handler, opens the resulting CSV with
the current compiled explorer, filters and selects records, and checks the
exported cells. The test supplies the intake response locally. Native intake,
browser mounting and installed persistence require separate checks.
