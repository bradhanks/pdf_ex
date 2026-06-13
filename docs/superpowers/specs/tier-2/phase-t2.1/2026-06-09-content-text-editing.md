# Phase T2.1 — Content Text Editing with Width Compensation

**Feature:** pdf_ex_idm_architecture (Tier 2)
**Parent spec:** `docs/superpowers/specs/2026-06-07-pdf-ex-idm-architecture-design.md` (§4, constraint E)
**Decomposition:** `docs/superpowers/specs/tier-2/2026-06-09-tier2-decomposition.md`
**Status:** IMPLEMENTED (2026-06-12) — `replace_text/3` round-trips on single-byte fonts; real `/Widths` metrics drive glyph positions everywhere; CID fonts rejected; corpus green (268 tests, dialyzer 0). Plan: `docs/superpowers/plans/2026-06-12-phase-t2.1-content-text-editing.md`.
**Baseline:** Tier 1 + hardening + foundation audit at `b3d3bcb` (247 tests; corpus + fuzz green, dialyzer 0)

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
3. **Width compensation** — when the replacement changes the run's advance
   AND a text-matrix-relative follower exists, the replacement op itself
   carries a trailing kern that restores the post-run text matrix (see D5).
   No operator outside the edited op's byte region is ever touched.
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
- **D5 — Compensation mechanics (RESOLVED, iteration 2).** Per ISO 32000-1
  §9.4.2 — confirmed by the interpreter's own implementation
  (`execute_op(:Td)` translates `tlm`, `interpreter.ex`; show ops advance
  only `tm` via `advance_text_matrix`) — `Td`/`TD`/`Tm`/`T*`/`'`/`"` all
  reset the text matrix from the *line* matrix (or absolutely). Followers
  positioned by any of them do NOT drift when this run's advance changes,
  and MUST NOT be patched (the draft's trailing-`Td` patch would have
  *introduced* drift; review flag was correct).

  The only drift-affected follower is a show op (`Tj`/`TJ`) that executes
  with no `tlm`-resetting operator in between — it inherits the advanced
  `tm`. Compensation is therefore **self-contained in the replacement op**:
  let `Δ = new_advance − old_advance` (text-space units at the run's font
  size, both sides computed with `Font.Metrics` over the op's operands —
  strings sum `advance_of/3`; `TJ` kern numbers contribute
  `−n/1000 × font_size`; `Tc`/`Tw` ignored, consistent with the
  interpreter, documented). Scan forward from the edited op within the same
  `BT` block: if the next operator in `{Tj, TJ, ', "}`∪{`Td, TD, Tm, T*,
  ET`} is a show op AND `Δ ≠ 0`, emit the replacement as `[(new) K] TJ`
  with `K = Δ × 1000 / font_size` — TJ kern semantics subtract
  `K/1000 × font_size` from the advance, restoring `tm` to the old
  end-of-run point, so every downstream byte stays identical. Otherwise
  emit the minimal form: `(new) Tj` for a `Tj` source, `[(new)] TJ` for a
  `TJ` source. Followers are never modified in either case.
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
- **Compensation (per resolved D5):**
  - `Td`-positioned follower: replace the first run → the follower's bytes
    are untouched AND its rendered position is unchanged (no patch, no
    drift — assert byte-identity of the region after the edited op).
  - Consecutive-`Tj` follower (`(A) Tj (B) Tj`, no positioning between):
    replace `(A)` with a different-advance string → replacement emitted as
    `[(new) K] TJ`; re-interpret and assert `(B)`'s glyph `x` is unchanged.
  - Same-advance replacement → no kern, minimal `(new) Tj` form.
  - `TJ` source with internal kerns: old advance includes the kern terms.
- **Guards:** Type0 font → `:cid_editing_unsupported`; unmappable grapheme
  (e.g. "→" in WinAnsi-less font) → `:unencodable_text`; same-text replace →
  empty dirty; compressed stream → `:unsupported_filter`.
- Gates: format / warnings-as-errors / dialyzer (0 — any warning is a
  regression) / full suite / corpus sweep stays clean.

"Done" = replace_text round-trips byte-minimally on single-byte fonts, real
metrics drive glyph positions everywhere, CID fonts are safely rejected, and
the corpus still passes.

## Dependencies

Phase 1 (serializer + dirty objects), Phase 3 (uid_index, Tokens regions,
projection invalidation). Soft: hardening corpus for regression safety.

## Open questions — RESOLVED (iteration 2, 2026-06-12)

- **Q1 (D5): RESOLVED** — `Td` is line-matrix-relative (confirmed against
  both §9.4.2 and `Interpreter.execute_op(:Td)`/`translate_matrix`, which
  operate on `tlm`). One correction to the question's own premise: `'`/`"`
  and `T*` flows also reset `tm` from `tlm` (they are line-advance ops), so
  they do NOT drift either. The complete drift set is: directly consecutive
  show ops with no intervening `tlm`-reset. D5 rewritten accordingly —
  compensation is a trailing kern inside the replacement op, never a patch
  of any follower.
- **Q2: RESOLVED — no run-id parameter in v1.** `replace_text` accepts
  glyph UIDs only. The `uid_index` value tuple
  `{:glyph, contents_ref, op_index, glyph_idx}` already exposes
  `op_index`, so T2.3 can mint stable run addresses without new index
  structures; adding a second addressing scheme now would widen the API for
  a consumer that doesn't exist yet.
- **Q3: RESOLVED — derive, don't hand-build.** The reverse map is generated
  mechanically: decode each byte 0–255 through the font's effective forward
  decoder (ToUnicode first, then encoding — same priority as
  `Decoder.decode/2`) and invert, keeping only single-grapheme results
  (multi-grapheme ligature names like `fi` are excluded; the caller's
  two-character "fi" encodes as two bytes, visually equivalent). Collisions
  resolve to the lowest byte (deterministic). This guarantees
  `decode(encode(g)) == g` by construction and can never diverge from
  decoder behavior — neither a full hand-maintained WinAnsi table nor an
  overrides-only inverse is needed.
