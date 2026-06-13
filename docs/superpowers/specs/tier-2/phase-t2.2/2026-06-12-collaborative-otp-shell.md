# Phase T2.2 — Collaborative OTP Shell

**Feature:** pdf_ex_idm_architecture (Tier 2)
**Parent spec:** `docs/superpowers/specs/2026-06-07-pdf-ex-idm-architecture-design.md` (§6; binding constraint J)
**Decomposition:** `docs/superpowers/specs/tier-2/2026-06-09-tier2-decomposition.md`
**Status:** IMPLEMENTED (2026-06-12) — supervised per-doc sessions apply Move/Update/Delete ops, reads bypass the server, killed-session snapshot survives in CacheOwner ETS and a restart reads it back; 279 tests + corpus + dialyzer 0. Plan: `docs/superpowers/plans/2026-06-12-phase-t2.2-collaborative-otp-shell.md`.
**Baseline:** T2.1 shipped at `b25ba86` (268 tests; corpus + dialyzer 0)

## Scope boundary

The first stateful code in the library: a write-coordination shell around the
pure Tier 1 / T2.1 functions. The functional core stays pure; the GenServer is
the only stateful component.

**In scope:**

1. **Operations as plain structs** (`PdfEx.Op.MoveGlyph`, `PdfEx.Op.UpdateText`,
   `PdfEx.Op.DeleteGlyph`) + a pure dispatcher `PdfEx.Op.apply_op(doc, op) ::
   {:ok, Document.t()} | {:error, Error.t()}` that routes each op to the
   existing pure functions. No Jason — wire encoding is the consumer's job.
   - `MoveGlyph{uid, x, y}` → `Convert.apply_visual_mutation/3`
   - `UpdateText{uid, text}` → `ContentEdit.replace_text/3`
   - `DeleteGlyph{uid}` → `ContentEdit.delete_glyph/2` (new; run-level replace
     with the addressed grapheme removed — reuses `replace_text` machinery).
2. **`PdfEx.CacheOwner`** (`:permanent` GenServer) — owns the public snapshot
   ETS table `:pdf_ex_document_cache` (`:public, read_concurrency: true`).
   **Binding constraint J:** the table is owned by this process, NOT by any
   session, so a session crash never destroys the snapshot it recovers from.
3. **`PdfEx.SessionRegistry`** (`Registry`) + **`PdfEx.SessionSupervisor`**
   (`DynamicSupervisor`) — one `DocumentSessionServer` per document, addressed
   `{:via, Registry, {PdfEx.SessionRegistry, doc_id}}`.
4. **`PdfEx.DocumentSessionServer`** (`use GenServer, restart: :transient`) —
   owns `op_history` + `dirty_set` only. Writes are serialized `GenServer.call`s
   wrapped in `:telemetry.span([:pdf_ex, :session, :apply], …)`. On `init` it
   seeds/reads its snapshot from the owner-held ETS.
5. **`PdfEx.Session`** facade — the public API:
   - `open(doc) :: {:ok, doc_id}` — generate id, seed snapshot, start session.
   - `apply_op(doc_id, op) :: {:ok, op} | {:error, Error.t()}` — server call.
   - `fetch(doc_id) :: {:ok, Document.t()} | {:error, :no_session}` — **pure
     read; bypasses the server**, reads the ETS snapshot directly.
   - `close(doc_id) :: :ok`.
6. **`PdfEx.Application`** — supervision tree (CacheOwner, SessionRegistry,
   SessionSupervisor); wired via `mod:` in `mix.exs`.

**Deferred (Tier 3 / later):** OT transforms / intention preservation across
concurrent edits (writes are server-authoritative sequential, total-order but
not intention-preserving — explicit v1); persistent op-log / durable undo
across crash; per-document ETS tables (single keyed table suffices for v1 and
matches §6's sketch; noted as a future contention optimization).

## Decisions (locked unless revisited in review)

- **D1 — Module home for ops.** The parent sketch names
  `PdfEx.Model.Operation.apply_op`; we consolidate the dispatcher and the op
  structs under one cohesive namespace `PdfEx.Op` (`PdfEx.Op.apply_op/2`,
  `PdfEx.Op.MoveGlyph`, …). Rationale: structs and their interpreter belong
  together; avoids a thin `Model.Operation` module that only delegates.
- **D2 — Single keyed cache table.** One public named table
  `:pdf_ex_document_cache` keyed by `doc_id`, owned by `CacheOwner` (matches
  the §6 code sketch). Per-document tables (the §6 "prefer" note) are a
  contention optimization deferred to when multi-doc load demands it.
- **D3 — doc_id generation.** `open/1` mints `System.unique_integer([:positive])`
  (lib code may use it; only Workflow *scripts* forbid `Date.now`/`Math.random`).
  `open/2` accepts an explicit `:id` for callers that manage their own ids.
- **D4 — Crash semantics.** `restart: :transient` → a session that dies
  abnormally is restarted by the DynamicSupervisor with the same `doc_id`;
  `init` re-reads the surviving snapshot from ETS and resets `op_history` to
  `[]` (undo history lost across crash, documented). Reads never block on
  restart — they hit ETS directly.
- **D5 — DeleteGlyph mechanics.** A glyph's `glyph_index` is its grapheme
  ordinal within its show-op run (interpreter contract). DeleteGlyph decodes
  the run, drops the grapheme at that ordinal, and calls `replace_text` with
  the shortened run — so deletion inherits T2.1's encoding, CID guard, and
  width compensation for free. Deleting the last grapheme of a run yields an
  empty string run (`() Tj`), which is legal.

## Domain & API

Pure op layer (no processes):
- `PdfEx.Op.apply_op(Document.t(), op) :: {:ok, Document.t()} | {:error, Error.t()}`
  where `op` is one of the three structs. Unknown op → `{:error, :unknown_op}`.

Stateful shell:
- `PdfEx.Session.open(Document.t(), keyword()) :: {:ok, doc_id}`
- `PdfEx.Session.apply_op(doc_id, op) :: {:ok, op} | {:error, Error.t()}`
- `PdfEx.Session.fetch(doc_id) :: {:ok, Document.t()} | {:error, :no_session}`
- `PdfEx.Session.close(doc_id) :: :ok`

`doc_id :: term()` (integer by default). `op_history` / `dirty_set` live only
in session state.

## Testing criteria (ExUnit)

- **Op dispatch (pure):** `apply_op` with each struct produces the same result
  as calling the underlying pure function directly; unknown struct → `{:error}`.
- **DeleteGlyph:** delete one glyph of `(Hello) Tj` → run becomes `(Hllo)`-style
  with the right grapheme removed; round-trips.
- **Session happy path:** open → apply UpdateText → `fetch` returns a doc whose
  `extract_text` shows the new text; `dirty_objects` has the `/Contents` ref.
- **Read bypass:** `fetch` works without the server processing a call (read a
  freshly-opened session's snapshot).
- **Crash recovery (the gate, fix J):** open, apply an op, capture the session
  pid; `Process.exit(pid, :kill)`; assert (a) `fetch` still returns the
  post-edit snapshot (the ETS table outlived the session), and (b) the
  DynamicSupervisor restarted a *new* session pid for the same `doc_id` that
  can accept a further `apply_op`.
- **Telemetry:** attach a handler to `[:pdf_ex, :session, :apply, :stop]`;
  assert it fires on a write.
- Gates: format / warnings-as-errors / dialyzer 0 / full suite / corpus clean.

"Done" = a document session applies MoveGlyph/UpdateText/DeleteGlyph through a
supervised per-doc GenServer, reads bypass it, and a killed session's snapshot
survives in the CacheOwner-held ETS and is read back by a restarted session.

## Dependencies

T2.1 (`ContentEdit.replace_text`), Phase 3 (`Convert.apply_visual_mutation`,
`Glyphs`). Adds `mod:` to `mix.exs` (first supervision tree).
