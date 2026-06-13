# Phase T3.2 — Opt-in Full Re-serialization

**Feature:** pdf_ex_idm_architecture (Tier 3)
**Parent spec:** `docs/superpowers/specs/2026-06-07-pdf-ex-idm-architecture-design.md` (§7, §8)
**Decomposition:** `docs/superpowers/specs/tier-3/2026-06-13-tier3-decomposition.md`
**Status:** IMPLEMENTED (2026-06-13) — `serialize(doc, mode: :full)` rewrites a single clean revision (renumbered, refs rewritten, ObjStm/XRef dropped, classic xref, no /Prev); semantic round-trip + dirty-fold + xref-stream-source tests pass; default incremental untouched. 310 tests + corpus + dialyzer 0. Plan: `docs/superpowers/plans/2026-06-13-phase-t3.2-full-reserialization.md`.
**Baseline:** T3.1 at `e052632` (304 tests; corpus + dialyzer 0)

## Scope boundary

A second serializer mode, opt-in via `Serializer.serialize(doc, mode: :full)`,
that rewrites the document as a **single clean revision** instead of an
incremental append. Explicitly **not byte-lossless** — the round-trip gate is
*semantic* (reopen → same page count + same extracted text), not byte equality.
The default (`mode: :incremental`, the only prior behavior) is unchanged.

**In scope:**

1. Enumerate every live object (all `xref_map` refs ∪ dirty inserts, minus
   dirty `:free` and free xref entries), resolved through the dirty overlay via
   `Resolver`.
2. **Drop container objects** that the fresh layout makes dead: `/ObjStm`
   (object streams — their contents are emitted as regular indirect objects)
   and `/XRef` (cross-reference streams — replaced by the new xref).
3. **Renumber** live objects to a compact `1..N` and **rewrite every
   `%Reference{}`** inside every object (and the trailer's `/Root`//`/Info`) to
   the new ids — the defining work of a full rewrite.
4. Emit `%PDF-<version>` header (version copied from the source) + one body +
   one **classic xref table** + a fresh trailer with `/Size`, remapped
   `/Root`//`/Info`, preserved `/ID` (hex), and **no `/Prev`** (single
   revision). Wrapped in the existing `:telemetry.span([:pdf_ex, :serialize])`.

**Deferred:** linearization / web-optimization (fast-web-view object ordering);
emitting compressed object streams in the output (output is uncompressed
indirect objects + classic xref — simplest correct form); preserving original
object numbers (renumbering is the point).

## Decisions (locked)

- **D1 — Renumber + rewrite, don't preserve numbers.** Compaction is the value;
  reference rewriting is a bounded recursive walk over COS values, and the
  semantic round-trip gate (page_count + extract_text) catches any broken ref.
- **D2 — Classic xref output regardless of source style.** A full rewrite emits
  a classic table for simplicity; the source's `xref_style` is irrelevant in
  full mode (it only governs incremental). Documented.
- **D3 — Streams kept as-is.** A resolved `%Stream{}` keeps its raw (still-
  filter-encoded) bytes and `/Filter`; `/Length` is already a direct integer
  matching `raw_bytes` (Resolver inlines indirect lengths). No decode/re-encode.
- **D4 — Dangling refs survive.** A `%Reference{}` to an object not in the live
  set (already dangling in the source) is left unchanged rather than dropped.
- **D5 — Unencrypted only.** `open/1` already refuses `/Encrypt`, so no
  encryption handling; `/Encrypt` cannot appear in a `%Document{}`.

## Domain & API

- `PdfEx.Serializer.serialize(Document.t(), mode: :full) :: binary()`
  (default `mode: :incremental` keeps all prior behavior, fixes A–I).
- Internal: `full_serialize/1`; reference-rewrite `remap_value/2`; live-object
  enumeration + container detection.

## Testing criteria (ExUnit)

- **Semantic round-trip (gate):** open a multi-page fixture, `serialize(mode:
  :full)`, reopen → same `page_count` and same `extract_text`.
- **Single revision:** output has exactly one `xref`/`startxref`/`%%EOF` and no
  `/Prev`; output is NOT a byte-prefix-extension of the source (it's a rewrite).
- **Renumber + rewrite:** a fixture whose catalog is a high object id → after
  full rewrite the catalog is reachable at its remapped id and pages resolve
  (proven by page_count succeeding).
- **Dirty applied:** a doc with a pending `replace_text`/page edit →
  `serialize(mode: :full)` → reopen shows the edit (dirty overlay folded in).
- **ObjStm source:** a compressed-object (xref-stream + ObjStm) fixture →
  full rewrite reopens with same pages/text and the output has no `/ObjStm`
  or `/XRef` stream objects (classic table only).
- **Default unchanged:** existing incremental serializer tests still pass.
- Gates: format / warnings-as-errors / dialyzer 0 / full suite / corpus clean.

"Done" = `mode: :full` emits a self-contained single-revision PDF (renumbered,
references rewritten, one xref, no `/Prev`) that reopens with identical pages
and text, while the default incremental path is untouched.

## Dependencies

`Resolver` (dirty-overlay resolution), `COS.Serializer`, `XRef.Builder`
(classic table), `COS.{Reference, Stream}`. No new deps.
