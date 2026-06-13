# Phase T2.3 — Semantic HTML + Reverse Text Mapping

**Feature:** pdf_ex_idm_architecture (Tier 2)
**Parent spec:** `docs/superpowers/specs/2026-06-07-pdf-ex-idm-architecture-design.md` (§5.2–5.3)
**Decomposition:** `docs/superpowers/specs/tier-2/2026-06-09-tier2-decomposition.md`
**Status:** IMPLEMENTED (2026-06-13) — semantic mode emits classified `data-uid` blocks; `apply_semantic_mutation/3` diffs an edited block into per-run `Op.UpdateText`s applied descending (UID-stable) and round-trips; 287 tests + corpus + dialyzer 0. Plan: `docs/superpowers/plans/2026-06-12-phase-t2.3-semantic-html-reverse-mapping.md`.
**Baseline:** T2.2 shipped (279 tests; corpus + dialyzer 0)

## Scope boundary

**In scope:**

1. **Semantic HTML** — `PdfEx.Convert.to_html(doc, mode: :semantic)`. Cluster
   each page's glyphs into y-band rows (reusing the Layout clustering idea),
   classify each row as `<h1>`/`<h2>`/`<li>`/`<p>` (heuristic, font-size +
   bullet/number prefix), and emit the row text with a `data-uids="u1 u2 …"`
   attribute listing every glyph UID in reading order. The UID list is the
   back-reference that makes HTML→PDF a replay against known elements.
2. **Reverse text mapping** — `PdfEx.Convert.apply_semantic_mutation(doc, uids,
   new_text)`: align `new_text` against the glyph sequence named by `uids`,
   split it back across the underlying show-op runs by a Myers string diff, and
   apply an `Op.UpdateText` per changed run (delegating to T2.1
   `ContentEdit.replace_text`). Also `semantic_ops(doc, uids, new_text)`
   returning the planned `[%Op.UpdateText{}]` without applying (consumer can
   route them through a session).

**Deferred:** `<table>` reconstruction and column reading-order (visual/extract
already do columns; semantic tables are Tier 3); rotated/superscript text
(best-effort, may misclassify); OT for concurrent multi-run edits in one render
cycle (Tier 3); reverse mapping of MoveGlyph from CSS (visual mode already has
`apply_visual_mutation`).

## Decisions (locked unless revisited in review)

- **D1 — Row = block, run = word-segment.** A semantic block is one y-band row.
  Its text is the row's show-op runs (grouped by `show_op_index`), ordered by
  min-x, joined by a single space; each run's text is its glyphs' chars
  concatenated. `data-uids` lists all glyph UIDs in reading order. This keeps
  block text aligned to run boundaries, which the reverse diff relies on.
- **D2 — Classification heuristic.** Per page, `median` = median glyph
  `font_size`. A row with max `font_size ≥ median*1.6` → `<h1>`; `≥ median*1.3`
  → `<h2>`; else if the row's trimmed text matches `^(\x{2022}|[-*]|\d+[.)])\s`
  → `<li>`; else `<p>`. Documented as best-effort.
- **D3 — Reverse diff alignment.** `old_text` = the runs' texts joined by a
  single space — identical to the block's displayed text (D5), so the user
  diffs against exactly what they edited. Each grapheme carries an owner: its
  run index, or `:sep` for the inter-run separator spaces (owned by no run).
  `String.myers_difference(old_text, new_text)` walks consuming the owner list:
  `:eq` → append to the owning run (skip `:sep`), set current run; `:del` →
  drop (advance); `:ins` → append to the current run (leading inserts → run 0,
  separator-adjacent inserts → the preceding run). Each run's new substring =
  its accumulated buffer (absent ⇒ `""`, a full deletion). Runs whose buffer ≠
  original text → an `Op.UpdateText{uid: run_first_uid, text: buffer}`.
- **D4 — UID stability under multi-run apply (critical).** Editing a run's text
  changes that run's glyph count, renumbering the seq-based UIDs of glyphs
  *after* it. Glyphs *before* an edited run keep their UIDs. Therefore
  `apply_semantic_mutation` applies the per-run ops in **descending
  `show_op_index` order**, threading the doc — each op's `uid` (captured from
  the original doc) stays valid because only higher runs have been edited.
  `semantic_ops/3` just returns the ops (the no-apply path); coordinating them
  across render cycles / a session is the consumer's job.
- **D5 — Row text vs block-displayed text.** The diff aligns on the run-joined
  `old_text` (runs joined by " "). The same join is used to render the block's
  text content, so the consumer edits exactly what the diff compares against.

## Domain & API

Off `PdfEx.Convert` (pure projections; no processes):
- `to_html(Document.t(), mode: :semantic) :: {:ok, binary()} | {:error, Error.t()}`
- `semantic_ops(Document.t(), [binary()] | binary(), String.t()) ::
  {:ok, [PdfEx.Op.UpdateText.t()]} | {:error, Error.t()}` — `uids` as a list or
  a space-joined string.
- `apply_semantic_mutation(Document.t(), [binary()] | binary(), String.t()) ::
  {:ok, Document.t()} | {:error, Error.t()}` — applies the ops descending.
- No-op: `new_text` equal to the run-joined old text → `{:ok, doc}` unchanged.

## Testing criteria (ExUnit)

- **Semantic HTML:** a page with a large-font title row + a body row →
  `<h1>`/`<h2>` for the title and `<p>` for the body, each with `data-uids`
  covering its glyphs; a bullet-prefixed row → `<li>`.
- **Reverse single-run:** `(Hello) Tj` block, edit to "Help" →
  `apply_semantic_mutation` round-trips (reopen+extract shows "Help"); one
  `/Contents` dirty.
- **Reverse multi-run:** `(Hello) Tj (World) Tj` rendered as one row
  "Hello World"; edit the second word → only the second run's `Op.UpdateText`
  is produced; reopen+extract shows the new text and the first word intact.
- **Descending-apply UID stability:** an edit that shortens run 0 AND changes
  run 1 applies both correctly (run 1 first, run 0 second).
- **No-op:** editing to the identical run-joined text leaves `dirty_objects`
  empty.
- Gates: format / warnings-as-errors / dialyzer 0 / full suite / corpus clean.

"Done" = semantic mode emits classified, `data-uid`-tagged blocks, and an
edited block's text is diffed back into per-run `Op.UpdateText`s that apply
losslessly through T2.1.

## Dependencies

T2.1 (`ContentEdit.replace_text`, `run_text`), T2.2 (`PdfEx.Op.UpdateText`),
Phase 3 (`Glyphs`, `Convert`), `PageTree`. `String.myers_difference/2` (stdlib).
