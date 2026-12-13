///|
/// Versioned policy and qualification disclosures included in each evidence bundle.
fn policies(tool : String, omit_empty~ : Bool = false) -> Json {
  match tool {
    "append" =>
      {
        "ordering": "Input order, then original logical record order (header is 1). No joins, deduplication, sorting or inference.",
        "values": "Exact strings, including blanks, duplicate records and formula-looking text; no execution or type coercion.",
        "retention": "All source bytes are retained, including unused/private columns. This is not redaction.",
        "authority": "Access, origin, capture time and restrictions are supplied by the user, not independently verified.",
      }
    "bibliography" =>
      {
        "identity": "Exact supplied string; no numeric conversion or generated IDs",
        "author": "One literal value; no splitting or inferred personal-name components",
        "issued": "Literal supplied text; no date or year inference",
        "availability": "Metadata and supplied abstract only; full text was not retrieved",
        "retention": "Complete original CSV retained, including unselected rows and unmapped columns; this is not redaction",
      }
    "correct" =>
      {
        "authority": "Permission, origin, restrictions, capture time and corrections are operator declarations; observations are not verified.",
        "coordinates": "Logical records and one-based columns in source.csv and corrected.csv are identical. Header is record 1. Every cell not listed in changes retains its exact string value.",
        "serialization": "The working copy uses quoted fields and CRLF record endings. The exact original bytes, including BOM and original line endings, remain in source.csv.",
        "values": "Exact case-sensitive, whitespace-sensitive strings; no trimming, type coercion, category inference or formula evaluation. Spreadsheet software may interpret formula-like text.",
        "retention": "Complete source and all rows/columns retained; this is not redaction.",
      }
    "recode" =>
      {
        "matching": "Exact case-sensitive strings, including whitespace and empty strings; no coercion or inferred categories",
        "originals": "All original columns and row order preserved; new column appended; original source bytes retained",
        "values": "Mapping is user-authored interpretation, not validation of observations. Formula-like values are inert text here; spreadsheet software may interpret them.",
        "retention": "Complete source retained; this is not redaction",
        "authority": "Source permission and capture metadata are supplied by the operator",
      }
    "unpivot" =>
      {
        "ordering": "Original record order, then original question-column order; plan click/order does not reorder evidence",
        "values": "Exact strings; no numeric/date coercion, response splitting, inference, imputation or formula execution",
        "empty": if omit_empty {
          "Only exactly empty strings omitted; whitespace-only answers retained; no absent/ragged cells accepted"
        } else {
          "All selected cells retained, including empty and whitespace-only answers"
        },
        "identity": "Logical source record and one-based question column identify each cell; duplicate/blank respondent labels do not merge rows",
        "retention": "The complete original CSV includes unselected/private cells; this bundle is not redaction",
        "authority": "Access, restrictions and capture metadata are user-supplied, not independently verified; observations are not validated",
      }
    "consolidate" =>
      {
        "matching": "Exact case-sensitive decoded string tuples. No trimming, Unicode normalization, numeric coercion or guessed keys. Empty means the empty string only.",
        "duplicates": "One entire original row is chosen. No cell merging, aggregation or inference. Error blocks all duplicate keys, even identical rows.",
        "ordering": "Groups appear in first-occurrence order. First/last means input logical record order, never observation time or quality.",
        "lineage": "Original header is logical record 1; multiline fields do not create extra records. The new consolidation_source_record column identifies the chosen original row; groups retain every member record.",
        "values": "Original cell text is unchanged. Formula-like text is inert here but spreadsheet software may execute it.",
        "retention": "Complete original source bytes, including omitted rows and private columns, are retained. This is not redaction.",
        "authority": "Access, origin, capture time, restrictions and duplicate interpretation are operator-declared and not verified.",
      }
    _ => {}
  }
}

///|
fn limitations(tool : String) -> Json {
  match tool {
    "append" =>
      [
        "Local mapped append only. Retained explorer JS consumer tests do not qualify installed browser, host intake, save/reopen, provider or release gates.",
      ]
    "bibliography" =>
      [
        "Native MoonFind intake/save and installed browser interoperability have not been run by this converter.",
        "This bounded CSL subset is not general Zotero compatibility or a full CSL validator.",
        "No source links, DOI services, providers or full text were fetched.",
      ]
    "correct" =>
      [
        "Local Node companion only; no provider, network, source licensing or observation validation.",
        "Keep the provenance companion with derived evidence; existing CSV intake does not automatically ingest this lineage.",
        "CLI conversion does not qualify browser mounting, native host intake, installed persistence or save/reopen.",
      ]
    "recode" =>
      [
        "Offline local transform; supplied observations and category meanings are not verified.",
        "Native host and installed browser save/reopen were not qualified by this CLI. No provider or network calls.",
      ]
    "unpivot" =>
      [
        "Local transform only; supplied observations and restrictions are not verified.",
        "Native CSV intake/save/reopen/export and installed browser integration are separate unrun qualification gates.",
        "No gateways, providers, links or other sources were contacted.",
      ]
    "consolidate" =>
      [
        "Local whole-row selection only; equal keys do not prove observations describe the same entity.",
        "Provenance JSON is not automatically loaded by CSV intake. Retain it and source.csv with the consolidated CSV.",
        "Native host, browser mounting, installed persistence, provider execution and full release gates are not qualified by this CLI.",
      ]
    _ => []
  }
}

///|
fn child_policies(keyed : Bool) -> Json {
  {
    "ordering": if keyed {
      "Parent array order, then lexical source member order (including numeric keys). child_index is the zero-based member ordinal within its own map. Repeated keys across parents remain separate. No Cartesian product, deduplication or inferred identity."
    } else {
      "Parent array order, then child array order. Zero-based indexes. No Cartesian product, deduplication or inferred identity."
    },
    "values": "Every present cell is its exact original JSON token, including quotes/escapes for strings and original number spelling. Companion _kind columns distinguish missing, null and value types; missing is an empty cell.",
    "lineage": "Pointers are RFC 6901 paths into the digest-bound source.json. span_utf16 is a half-open range in the decoded source, including a leading BOM if present; not byte offsets. A member_key cell uses the member value pointer as its location and its own exact key-token span; JSON Pointer cannot address a key token.",
    "omissions": if keyed {
      "Empty and missing maps require explicit error or skip. Null, wrong container types, unsupported child mode, duplicate decoded keys within one object and scalar traversal refuse. All skipped parents stay inventoried."
    } else {
      "Empty and missing arrays require explicit error or skip. Null, wrong container types, unsupported child mode, duplicate decoded keys within one object and scalar traversal refuse. All skipped parents stay inventoried."
    },
    "retention": "Complete original bytes, including unselected/private data, are retained. This is not redaction.",
    "authority": "Access, origin, restrictions and capture time are operator-declared. Import does not validate claims or authorize actions.",
  }
}

///|
let child_limits : Json = [
  "Provenance sidecar is not automatically consumed by ordinary CSV intake. Keep it with source.json and observations.csv.",
  "Raw JSON cell strings are evidence text, not decoded spreadsheet data. No numeric conversion, date parsing, scoring or formula execution.",
  "No browser, native host, persistence, provider, production or autonomy qualification.",
]
