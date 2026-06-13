# Phase T3.4 — TrueType Subset Surgery

**Feature:** pdf_ex_idm_architecture (Tier 3)
**Parent spec:** `docs/superpowers/specs/2026-06-07-pdf-ex-idm-architecture-design.md` (§8; `PdfEx.Font.Surgery`)
**Decomposition:** `docs/superpowers/specs/tier-3/2026-06-13-tier3-decomposition.md`
**Status:** IMPLEMENTED (2026-06-13) — `Surgery.subset_truetype/2` parses the sfnt, computes composite-glyph closure, rebuilds glyf/loca (empty outlines for dropped glyphs), recomputes per-table checksums + head.checkSumAdjustment, passes other tables through; OTTO/garbage refused. Renumbering + CFF + PDF integration deferred (documented). 328 tests + corpus + dialyzer 0. Plan: `docs/superpowers/plans/2026-06-13-phase-t3.4-truetype-subset.md`.
**Baseline:** T3.3 at `867e6be` (319 tests; corpus + dialyzer 0)

## Scope boundary

`PdfEx.Font.Surgery.subset_truetype(font_binary, keep_glyph_ids)` produces a
smaller valid TrueType (`sfnt`) font that retains the given glyph ids (and
their composite-glyph dependencies) and **empties the outlines of all other
glyphs**. The largest phase; scoped to the correct, bounded baseline.

**In scope:**

1. **sfnt parse:** offset table + table directory; slice each table's bytes.
   Read `head.indexToLocFormat`, `maxp.numGlyphs`.
2. **loca parse:** short (uint16×2) and long (uint32) formats → per-glyph
   `glyf` byte ranges.
3. **Composite-glyph closure:** a `glyf` record with `numberOfContours < 0` is
   composite; walk its components (honoring `ARG_1_AND_2_ARE_WORDS`,
   `WE_HAVE_A_SCALE` / `_AN_X_AND_Y_SCALE` / `_A_TWO_BY_TWO`,
   `MORE_COMPONENTS`) to gather referenced glyph ids, transitively. The kept set
   is closed under composition so composites stay renderable.
4. **Rebuild `glyf` + `loca`:** kept glyphs (closure) keep their record bytes
   (padded to a 2-byte boundary); all others become empty (zero-length). New
   `loca` chooses short or long format by max offset.
5. **Re-emit sfnt:** rebuilt directory (4-byte-aligned table data, sorted tags),
   recomputed per-table checksums and `head.checkSumAdjustment`
   (`0xB1B0AFBA − checksum(whole font)`), updated `head.indexToLocFormat`.
   Tables other than `glyf`/`loca` pass through unchanged.

**Deferred (documented):**
- **Glyph renumbering / compaction** (keep ids stable → `cmap`/`hmtx`/composite
  component indices need no rewrite; renumbering is a larger follow-up).
- **CFF / OpenType-CFF (`OTTO`)** subsetting — its own multi-session effort;
  `subset_truetype` returns `{:error, :not_truetype}` for `OTTO`.
- **PDF integration** (replacing a `FontFile2` stream + gathering used glyph ids
  from content streams) — a separate surgery-into-document layer; this phase
  delivers the standalone byte→byte subsetter.

## Decisions (locked)

- **D1 — Glyph-retaining, not renumbering.** Empty the dropped glyphs' outlines
  but keep `numGlyphs` and all glyph ids; `cmap`/`hmtx`/`post` pass through
  untouched and stay valid. This is the safe correct baseline and the bulk of
  the size win (outline data) is still captured.
- **D2 — Opaque glyph bytes except composite headers.** Kept simple glyphs are
  copied verbatim; only `numberOfContours` and (for composites) the component
  flag/index stream are parsed. No outline interpretation.
- **D3 — Always recompute checksums + checkSumAdjustment.** Correct per the
  spec; tested by re-parsing the output and validating the head adjustment.
- **D4 — loca format chosen by output size.** Short if every offset is even and
  `< 0x20000`; else long. `head.indexToLocFormat` updated to match.
- **D5 — Non-TrueType refused.** `OTTO` (CFF) and unrecognized sfnt versions →
  `{:error, :not_truetype}` / `{:error, :unsupported_font}`. Missing required
  tables (`head`/`maxp`/`loca`/`glyf`) → `{:error, :malformed_font}`.

## Domain & API

- `PdfEx.Font.Surgery.subset_truetype(binary(), [non_neg_integer()]) ::
  {:ok, binary()} | {:error, atom()}`.
- Internal `PdfEx.Font.TrueType`: `parse/1` (directory + head/maxp/loca), glyph
  byte access, composite component ids.
- Test-only `PdfEx.Support.TrueTypeBuilder`: emits a minimal valid sfnt
  (head/maxp/loca/glyf, optional extra table) with chosen glyphs incl. a
  composite — the fixture maker (real font binaries aren't in the repo).

## Testing criteria (ExUnit)

- **Parse:** builder font with 4 glyphs → `TrueType.parse` reads `numGlyphs`,
  loca offsets, and per-glyph bytes correctly (short and long loca).
- **Composite closure:** glyph 3 is a composite referencing glyph 1 → closure of
  `[3]` is `{1, 3}`; closure of `[2]` is `{2}`.
- **Subset round-trip (gate):** `subset_truetype(font, [1])` → re-parse the
  output: `numGlyphs` unchanged; glyph 1 bytes preserved; glyphs 2 and 3 empty;
  output re-parses and `head.checkSumAdjustment` validates against a fresh
  whole-font checksum; total size ≤ input.
- **Composite kept:** `subset_truetype(font, [3])` keeps glyph 3 AND glyph 1
  (non-empty), glyph 2 empty.
- **Passthrough table preserved:** an extra table's bytes are byte-identical in
  the output.
- **Guards:** `OTTO`-tagged input → `:not_truetype`; truncated/garbage →
  `:malformed_font`/`:unsupported_font` (never a crash).
- Gates: format / warnings-as-errors / dialyzer 0 / full suite / corpus clean.

"Done" = `subset_truetype` turns a TrueType font + keep-set into a valid,
smaller TrueType font with composite dependencies retained and a correct
`checkSumAdjustment`, refusing CFF/garbage cleanly.

## Dependencies

Pure binary work; no other phases. (Future: a document-integration layer wiring
this to `FontFile2` + glyph-usage collection.)
