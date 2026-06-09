# Phase T2.1 — Content Text Editing with Width Compensation

**Feature:** pdf_ex_idm_architecture (Tier 2)
**Parent spec:** `docs/superpowers/specs/2026-06-07-pdf-ex-idm-architecture-design.md` (§4, constraint E)
**Decomposition:** `docs/superpowers/specs/tier-2/2026-06-09-tier2-decomposition.md`
**Status:** DRAFT — under spec-editor iteration
**Baseline:** Tier 1 + hardening at `d50dda3` (185 tests; corpus + fuzz green)

## Scope boundary

**In scope** — the first capability that *changes text content*, plus the font
metrics it requires:

1. **Real font metrics (`PdfEx.Font.Metrics`)** — parse `/Widths` +
   `/FirstChar` + `/LastChar` and `/MissingWidth` (from `/FontDescriptor`)
   into a per-font metric map; `advance_of(metrics, code, font_size)` returns
   the horizontal advance in text-space units. Fall back to the existing
   `font_size * 0.6` heuristic when a font has no usable `/Widths`.
   - Wire into `PdfEx.Content.Interpreter` so fragment widths and per-glyph
     `x` positions use real metrics — this improves extraction and visual
     HTML fidelity for *all* documents, not just edited ones.
2. **Run-level text replacement
   (`PdfEx.ContentEdit.replace_text(doc, uid, new_text)`)** — replaces the
   *entire string of the show op* containing `uid` (run-level, not
   glyph-splice; see Decisions). Token-span patch via
   `PdfEx.Content.Tokens.parse_ops/1` regions — never regenerates the stream.
3. **Width compensation** — when the replacement changes the run's advance,
   patch the *immediately following* relative positioning operator (`Td`/`TD`)
   in the same `BT` block by the width delta so the rest of the line doesn't
   drift. Absolute `Tm` spans after the edit are untouched (they don't drift).
4. **CID guard (constraint E, binding)** — editing ops detect composite fonts
   (`/Subtype /Type0`, or a 2-byte CMap on the decoder) and return
   `{:error, :cid_editing_unsupported}`. Extraction behavior is unchanged.

**Deferred** — glyph-level splice inside a run (T2.3's semantic diff
delegates run-level replacements, so the run primitive is sufficient);
compressed-stream patching; `'`/`"` show-op editing (rewrite as error
`:unpatchable_show_op` v1); kern-array (`TJ` number) re-balancing beyond the
trailing-`Td` compensation; OT/collaboration (T2.2); font subsetting (Tier 3).

## Decisions (spec-editor, locked unless revisited in review)

- **D1 — Run-level replacement.** The parent spec sketches glyph-index
  patching; T2.1 ships `replace_text` at show-op granularity. Rationale: a
  glyph splice inside a `Tj` string is expressible as run-level replace with
  the spliced result by any caller that has the run's text (one line of
  caller code), while the inverse is not true; and T2.3's semantic mutation
  needs exactly the run primitive. The `uid` parameter still addresses a
  glyph — the op containing it is the patch target.
- **D2 — Re-encoding scope.** `new_text` must be encodable in the font's
  *single-byte* encoding. v1 builds a reverse map from the decoder's
  effective encoding (base encoding + `/Differences`): UTF-8 grapheme →
  byte. Any grapheme without a mapping → `{:error, :unencodable_text}`
  (never silently dropped or mojibake'd).
- **D3 — String form on re-emit.** The patched operand is always emitted as
  a *literal* string with `PdfEx.COS.PdfString.escape/1`, even if the source
  was a hex string — both are legal; literal is what the escaping helper
  guarantees. Bytes ≥ 0x80 are emitted raw inside the literal (legal per
  ISO 32000-1).
- **D4 — `TJ` arrays.** Replacing a run that is a `TJ` op replaces the whole
  array with a single-string array `[(new)]` — kern numbers inside the old
  array are dropped *for that run* (their visual effect is superseded by the
  new text) and the trailing-`Td` compensation still applies. Documented.
- **D5 — Compensation mechanics.** Let `Δ = new_advance − old_advance`
  (text-space units at the run's font size). If the next positioning op
  after the show op *within the same BT block* is `Td`/`TD`, patch its `tx`
  to `tx − Δ`... **[REVIEW: sign — Td is relative to the line matrix start,
  not the previous run's end; if the producer used `Td` line-relative
  positioning, the following span does NOT drift when this run's width
  changes, and compensation must be a NO-OP. Compensation is only needed for
  positioning that is relative to the current point — which `Td` is not.
  Resolve in review iteration 2 against ISO 32000-1 §9.4.2 before
  implementation.]** If no relative positioning follows, no compensation.
- **D6 — Mutation invalidates projections.** Like Phase 3 mutations:
  `glyphs`/`uid_index` reset to `nil`, only the `/Contents` object dirtied,
  uncompressed streams only (`:unsupported_filter` otherwise).

## Migrations

None — pure library.

## Domain & API

Pure functions over `%Document{}`; no processes.

- `PdfEx.Font.Metrics.from_font_dict(doc, font_dict) :: {:ok, t()} | {:error, Error.t()}`
  — `t()` carries `widths :: %{code => units}`, `missing_width`, `first_char`.
- `PdfEx.Font.Metrics.advance_of(t() | nil, code, font_size) :: float()`
  — `/Widths` are glyph-space (÷1000 × font_size); `nil` metrics → heuristic.
- `PdfEx.ContentEdit.replace_text(Document.t(), uid :: binary(), String.t()) ::
  {:ok, Document.t()} | {:error, Error.t()}` with reasons:
  `:unknown_uid | :cid_editing_unsupported | :unencodable_text |
  :unsupported_filter | :unpatchable_show_op`.
- No-op safety: replacing a run with its current text leaves `dirty_objects`
  untouched (fix A short-circuit preserved).

Context boundary: metrics in `PdfEx.Font.Metrics`; patching in
`PdfEx.ContentEdit`; escaping stays in `PdfEx.COS.PdfString`; UID lookup via
the Phase 3 `uid_index`; serialization untouched (Phase 1).

## Testing criteria (ExUnit; extend `PdfFixtures`)

- **Metrics:** font with `/Widths [600 500 …] /FirstChar 65` → `advance_of`
  for `A`/`B` matches; missing codes → `/MissingWidth`; no-`/Widths` font →
  heuristic; indirect `/Widths` array reference resolves (corpus lesson).
- **Interpreter integration:** glyph `x` positions for a `/Widths` font use
  real advances (assert ≠ 0.6 heuristic where widths differ).
- **Replace round-trip (the gate):** `(Hello) Tj` → `replace_text` →
  serialize → reopen → extract shows the new text; a following
  absolute-`Tm` span is byte-identical; only one `/Contents` dirty; original
  bytes are a prefix.
- **Compensation:** per D5 resolution — test the drift behavior the spec
  lands on, with a two-runs-on-one-line fixture.
- **Guards:** Type0 font → `:cid_editing_unsupported`; unmappable grapheme
  (e.g. "→" in WinAnsi-less font) → `:unencodable_text`; same-text replace →
  empty dirty; compressed stream → `:unsupported_filter`.
- Gates: format / warnings-as-errors / dialyzer (3 accepted) / full suite /
  corpus sweep stays clean.

"Done" = replace_text round-trips byte-minimally on single-byte fonts, real
metrics drive glyph positions everywhere, CID fonts are safely rejected, and
the corpus still passes.

## Dependencies

Phase 1 (serializer + dirty objects), Phase 3 (uid_index, Tokens regions,
projection invalidation). Soft: hardening corpus for regression safety.

## Open questions for review iterations

- Q1 (D5): confirm `Td`'s line-matrix-relative semantics ⇒ compensation may
  be a no-op for `Td`-positioned followers; what *does* drift is subsequent
  text in the SAME run continuation (`'`/`"`/`T*` flows) — re-derive the
  compensation target set from ISO 32000-1 §9.4.2 and adjust D5/tests.
- Q2: should `replace_text` accept a run-id (op-level UID) in addition to a
  glyph uid? (T2.3 will want stable run addressing.)
- Q3: WinAnsi reverse map — full table or ASCII + `@win_ansi_overrides`
  inverse only? (Decoder already has the forward overrides.)
