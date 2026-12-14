# MoonFind architecture

MoonFind is a MoonBit-native MoonSuite domain pack for general, evidence-backed research jobs. General job intake, delivery contracts, and local evidence parsers live in the native MoonBit module (`vectie/moonfind`), while the interactive research studio runs as a MoonBit-to-JavaScript Rabbita web application in `ui/rabbita-moonfind/`.

Related design documents cover adjacent concerns in depth:

- [Product contract](PRODUCT_CONTRACT.md) defines maturity, capability status, evidence security, and release gates.
- [Product structure](PRODUCT_STRUCTURE.md) maps MoonSuite v2 product layers to repository paths.
- [Responsibility and testability](RESPONSIBILITY_AND_TESTABILITY.md) defines ownership boundaries across MoonClaw, MoonTown, MoonBook, and MoonFlow.
- [Execution and capability truth](EXECUTION_AND_CAPABILITY_TRUTH.md) specifies the append-only execution journal, loopback pack adapter, and cross-product graph projection.

## Module and package layout

The root `moon.mod` declares `vectie/moonfind` with `preferred_target = "native"` and depends on `moonbitlang/async`, `moonbitlang/x`, `vectie/moonlib`, and `hustcer/fzip`. Packages split cleanly along domain, host, adapter, and UI boundaries:

| Package or directory | Responsibility |
| --- | --- |
| `research/` | General job contracts (`job.mbt`), briefs and snapshots (`brief.mbt`, `brief_snapshot.mbt`), pipeline types, and local evidence parsers (`bibtex.mbt`, `csl.mbt`, `csv.mbt`, `endnote.mbt`, `nbib.mbt`, `ris.mbt`, `local_input.mbt`). |
| `humanoid/` | Humanoid robotics domain profile and deterministic relevance ranking (`profile.mbt`). |
| `series/` | Curated series use-case catalog (`catalog.mbt`) published as `moonsuite.series-use-case.v1`. |
| `hardening/` | Fail-closed provider policy decisions (`provider.mbt`), hostile-PDF full-text evidence validation (`document.mbt`), and pure restart recovery (`recovery.mbt`). |
| `arxiv/` | Public arXiv Atom feed parsing, query construction, and metadata/abstract acquisition (`atom.mbt`, `query.mbt`, `provider.mbt`). |
| `agent/` | Construction and validation of bounded `moonclaw.mooncode.v1` analysis packets (`packet.mbt`). |
| `app/` | Read-only workspace and public-listing projections for the UI (`projection.mbt`, `public_listing_projection.mbt`). |
| `closed_loop/` | Review pipeline state and MoonBook Bookkeeper handoff records (`handoff.mbt`, `review_pipeline.mbt`). |
| `moontown/` | MoonTown `research-salon` scenario generation, typed handoffs, pack mailbox bridge, and local corpus support (`scenario.mbt`, `handoff.mbt`, `pack_bridge.mbt`, `pack_mailbox.mbt`, `local_corpus.mbt`). |
| `integration/` | Cross-product execution records, 63-stage robotics desired-graph projection, and fail-closed request materialization (`contracts.mbt`, `execution.mbt`, `graph_projection.mbt`, `request_materialization.mbt`, `request_template_registry.mbt`). |
| `public_search/` | Sanitized `moonsuite.public-listing.v1` admission and deterministic organic ranking (`admission.mbt`, `ranking.mbt`, `types.mbt`). |
| `host/` | Native HTTP/service layer backing the Rabbita UI: job lifecycle (`jobs.mbt`), delivery verification and ZIP export (`delivery.mbt`, `delivery_report.mbt`, `delivery_zip.mbt`), brief export (`brief.mbt`, `brief_export.mbt`), review and receipt ingestion (`review.mbt`, `review_receipt.mbt`, `moonflow_review_receipt.mbt`, `moontown_result_ingest.mbt`), model routing (`model_route.mbt`), and read-only QA (`qa_session.mbt`). |
| `store/` | Workspace path layout, JSON persistence (`store.mbt`), and fsynced append-only capability execution journaling (`execution_journal.mbt`). |
| `pack_adapter/` | Deterministic loopback adapter for MoonClaw installed-pack tool invocation (`adapter.mbt`, `contracts.mbt`, `storage.mbt`). |
| `suitepack/` | Domain pack manifest representation and validation (`manifest.mbt`). |
| `cmd/main/` | CLI entry point for fixtures, live arXiv intake, full-text recording, recovery, MoonTown ingestion, robotics graph publication, and UI export. |
| `cmd/ui_host/` | Native HTTP server serving the compiled Rabbita bundle and `/api/...` routes on loopback port `4313`. |
| `cmd/pack_adapter_host/` | Loopback HTTP server exposing `/v1/pack-tool/submit` and `/v1/pack-tool/reconcile` on port `4314`. |
| `ui/rabbita-moonfind/` | Separate MoonBit JS module (`@vectie/moonfind-rabbita`, built with Vite) implementing the general job studio, offline brief workbench, evidence explorers, and specialized run views. |

Pack metadata and static contracts live alongside the packages:

- `pack.json` declares the domain pack identity, tool entries, book templates, template catalogs, and 28 versioned schemas.
- `schemas/` holds JSON Schemas for jobs, delivery manifests, delivery evidence, runs, handoffs, reviews, and public search contracts.
- `workflows/` stores desired cross-product workflow definitions, including the 63-stage `humanoid-robotics-suite.v1.json`.
- `providers/` and `adapters/moonflow/` store deny-by-default provider policy templates, public-listing ranking ports, and `moonflow.adapter.v2` declarations.
- `templates/` and `book/` hold the series template catalog and research-book template.

## Data and control flows

MoonFind supports four distinct operational paths. Each path persists typed JSON artifacts and avoids hidden model calls.

### 1. General research job delivery

1. A user creates a brief in the Rabbita UI (`/apps/moonfind/jobs`) or via `host/jobs.mbt`, attaching pasted text, bibliographic files, arXiv abstracts, or public HTTPS snapshots.
2. `host/jobs.mbt` persists the job under `.moonsuite/products/moonfind/jobs/<job-id>/` with `job.json` and source snapshots in `input/`.
3. When a MoonClaw gateway is configured, the host persists the Cowork session before planning, tracks proposal and run IDs for reconnection, and supports **Resume run** when MoonClaw pauses for missing information.
4. Finished files are collected into `outputs/`. **Revise** creates a child job carrying prior outputs and original sources in `input/`.
5. **Verify delivery** (`host/delivery.mbt`) checks `delivery-evidence.json`, file presence, exact acceptance criteria, and current SHA-256 digests before issuing `delivery-manifest.json`. Any post-verification byte change marks the manifest stale. `host/delivery_zip.mbt` packages the complete bundle using `hustcer/fzip`.

### 2. Specialized evidence and learning loop

1. `arxiv/` and `humanoid/` acquire point-in-time paper records and rank them deterministically.
2. Full text enters a packet only after `hardening/provider.mbt` allows the use and `hardening/document.mbt` validates a digest-bound, network-disabled isolation receipt.
3. The host appends `prepared` and `submitting` entries to `capability-execution.jsonl`. MoonClaw invokes `moonfind/research.prepare-analysis@0.1.0` through `cmd/pack_adapter_host`, which validates the immutable attempt against `run.json` and emits a `moonclaw.mooncode.v1` command.
4. Rabbita submits that exact command to MoonClaw Cowork and checkpoints the session and run IDs through the host before polling.
5. `moontown/` exports a versioned `moontown-handoff.json` for cross-paper deliberation. `host/moontown_result_ingest.mbt` and `cmd/main` require both the run-bound receipt and typed reducer output before allowing `review`.
6. Named-human review binds validated synthesis IDs, produces a MoonBook Bookkeeper deliverable candidate (`closed_loop/`), and records MoonFlow capability observations without self-installing capabilities.

### 3. Offline brief studio and local evidence preparation

The Rabbita workbench at `/apps/moonfind/briefs` operates entirely offline on local files. Users import BibTeX, CSL JSON, NBIB, RIS, EndNote, CSV, JSON/JSONL, RSS 2.0, Atom, Netscape bookmarks, bounded `.eml` mail, Slack exports, and WebVTT/SRT transcripts. Derived tables, cell corrections, category recodings, record consolidations, passage memos, and choice worksheets preserve original bytes and locators in browser storage or exported dossiers. Local preparation never triggers remote fetches, provider calls, or delivery approval.

### 4. Cross-suite robotics desired graph

`cmd/main -- publish-robotics-graph` loads `workflows/humanoid-robotics-suite.v1.json`, validates all 63 stage requests against `integration/request_template_registry.mbt`, and calls `project_desired_graph` against an explicit `moonflow.capability-catalog.v1` and evaluation timestamp. Publication fails closed on any missing, expired, or drifted operation. On success, it writes `flow/desired-graph.json`, `flow/work-graph.json` (`moonsuite.work-model.v1`), and `flow/capability-catalog.json` into the target MoonBook.

## Storage layout

All durable native state lives under the configured workspace root:

- `.moonsuite/products/moonfind/jobs/<job-id>/` stores general job definitions (`job.json`), mounted inputs (`input/`), collected files (`outputs/`), `delivery-evidence.json`, and `delivery-manifest.json`.
- `.moonsuite/products/moonfind/runs/<run-id>/` stores specialized run state (`run.json`), `moonclaw-command.json`, `fulltext-evidence.json`, append-only `capability-execution.jsonl`, `recovery.json`, `moontown-handoff.json`, and `workspace.json`.
- `.moonsuite/products/moonfind/pack-tool-attempts/<idempotency-digest>/` stores immutable pack-adapter requests and materialized command receipts.

## Boundaries and invariants

- **Single agent runtime**: MoonFind constructs typed packets and validates outputs, while MoonClaw executes all model and agent work. No code in MoonFind calls a model provider directly.
- **Fail-closed admission**: Provider licensing, hostile-PDF isolation, MoonTown receipt ingestion, and robotics graph projection reject incomplete or expired inputs before mutating target state.
- **No self-approval**: Delivery manifests certify byte integrity and submitted check receipts for researcher review. Scientific acceptance and capability activation require named human review and external MoonBook or MoonFlow authority.
- **Loopback security**: `cmd/pack_adapter_host` enforces exact loopback `Host`, same-origin `Origin`, `application/json`, and bounded `Content-Length`, and rejects symbolic-link escapes on evidence writes.
