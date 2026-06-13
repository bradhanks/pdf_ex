# Phase T3.3 — CID / Identity-H Text Editing

**Feature:** pdf_ex_idm_architecture (Tier 3)
**Parent spec:** `docs/superpowers/specs/2026-06-07-pdf-ex-idm-architecture-design.md` (§8; lifts binding constraint E)
**Decomposition:** `docs/superpowers/specs/tier-3/2026-06-13-tier3-decomposition.md`
**Status:** IMPLEMENTED (2026-06-13) — `replace_text` edits Identity-H Type0 text (explicit two_byte decode, `/W` CID widths, inverted-ToUnicode re-encode, hex emission); non-Identity-H / no-ToUnicode Type0 still refused; single-byte path unchanged. 319 tests + corpus + dialyzer 0. Plan: `docs/superpowers/plans/2026-06-13-phase-t3.3-cid-identity-h-editing.md`.
**Baseline:** T3.2 at `35cd391` (310 tests; corpus + dialyzer 0)

## Scope boundary

Lift the constraint-E ban for **composite Type0 fonts with `/Identity-H`
encoding** so `ContentEdit.replace_text` (and the `Op`/`OT`/semantic paths that
delegate to it) work on 2-byte CID text. All other composite encodings stay
refused (`:cid_editing_unsupported`).

**In scope:**

1. **Explicit 2-byte decoding.** The decoder currently picks 2-byte mode by a
   heuristic (any ToUnicode key > 255), which is wrong for Identity-H fonts with
   sub-256 CIDs. Add an explicit `two_byte` flag the `Loader` sets for
   Type0/Identity-H, so decoding is correct regardless of CID range. (Also
   fixes extraction of such fonts.)
2. **CID widths (`PdfEx.Font.CIDMetrics`).** Parse the descendant CIDFont's
   `/W` array (both `c [w …]` and `c_first c_last w` forms) + `/DW` default into
   a CID→width map; `advance_of(cidm, cid, font_size)`.
3. **2-byte re-encoding.** `Decoder.encode_cid/2`: invert the ToUnicode CMap
   (utf8 grapheme → 2-byte code, lowest code on collision) and pack big-endian;
   unmapped grapheme → `{:error, :unencodable_text}`.
4. **CID-aware `ContentEdit`.** `Loader` reports `cid: true` + a `CIDMetrics`
   for Identity-H Type0; `locate` allows it; `do_replace` branches on an
   encoding strategy: code-stepping for advances (2 bytes/code), `encode_cid`
   for re-encoding, and **hex-string emission** (`<HEX>`), not literal `(...)`.
   D5 width compensation and `[<HEX> K] TJ` kerning carry over unchanged.

**Deferred:** non-Identity-H CMaps (named/embedded CMap streams); CIDFontType0
(CFF) *glyph* surgery (T3.4 territory — editing only re-encodes existing CIDs,
no glyph injection); fonts without `/ToUnicode` (refused — no inverse to
encode through); vertical writing (`/Identity-V`).

## Decisions (locked)

- **D1 — Identity-H only, ToUnicode required.** Editing requires
  `/Subtype /Type0` + `/Encoding /Identity-H` + a usable `/ToUnicode` (the only
  inverse we have for utf8→CID). Missing any → `:cid_editing_unsupported`.
- **D2 — Re-encode through inverted ToUnicode, not the font program.** We do not
  parse the embedded font; we map utf8→CID by inverting ToUnicode. So
  `replace_text` can only produce CIDs that already appear in the font's
  ToUnicode (i.e. glyphs the document already references). New glyphs are T3.4.
- **D3 — Hex-string operands.** CID runs re-emit as `<HEX>` (2 bytes/CID),
  matching how Type0 text is normally written and avoiding literal-string
  escaping of NUL-heavy 2-byte data.
- **D4 — Encoding strategy in `ctx`.** `ContentEdit.locate` resolves a
  per-font strategy (`:single_byte` | `:cid`) carrying the right
  encode/advance/emit; `do_replace`/`build_replacement` branch on it. Keeps the
  single-byte path (T2.1) byte-for-byte unchanged.
- **D5 — Loader split metrics.** `Loader.load` returns `metrics` (single-byte
  `%Metrics{}` | nil, for the interpreter — unchanged) and `cid_metrics`
  (`%CIDMetrics{}` | nil) + `cid` boolean. The interpreter ignores the new
  fields (CID extraction width stays heuristic; not a regression).

## Domain & API

- `PdfEx.Font.CIDMetrics.from_descendant(doc, cidfont_dict) :: {:ok, t()} |
  {:error, _}`; `advance_of(t() | nil, cid, font_size) :: float()`.
- `PdfEx.Font.Decoder` gains `two_byte` in the decoder map + `encode_cid/2`.
- `PdfEx.Font.Loader.load/2` → `%{dict, decoder, metrics, cid_metrics, cid}`.
- `PdfEx.ContentEdit.replace_text/3` unchanged signature; now succeeds on
  Identity-H Type0. New `@known_names`: `:DescendantFonts, :DW, :Identity,
  :"Identity-H", :CIDToGIDMap`.

## Testing criteria (ExUnit)

- **CIDMetrics:** `/W [65 [500 600]]` + `/DW 1000` → advance for CID 65/66 and
  default for an out-of-range CID; `c_first c_last w` range form parsed.
- **Decoder:** an Identity-H decoder (two_byte: true) decodes `<00410042>` →
  "AB" even though both CIDs < 256; `encode_cid` round-trips "AB" → `<<0,65,0,66>>`;
  unmapped grapheme → `:unencodable_text`.
- **Edit round-trip (the gate):** an Identity-H fixture showing `<004100420043>`
  ("ABC") → `replace_text(uid, "CBA")` → serialize → reopen → extract "CBA";
  operand re-emitted as a hex string; only the `/Contents` dirty.
- **Guard:** a Type0 font *without* `/ToUnicode`, or non-Identity-H encoding,
  still returns `:cid_editing_unsupported`.
- **Single-byte unchanged:** all T2.1 ContentEdit tests still pass byte-identically.
- Gates: format / warnings-as-errors / dialyzer 0 / full suite / corpus clean.

"Done" = `replace_text` edits Identity-H Type0 text losslessly (2-byte decode,
inverted-ToUnicode re-encode, CID-width compensation, hex emission), other
composite fonts stay safely refused, and the single-byte path is untouched.

## Dependencies

T2.1 (`ContentEdit`, `Font.Metrics`, `Font.Loader`, `Font.Decoder`), Phase 3
(`Glyphs`), `Font.CMap`. Extends `@known_names` in `COS.Parser`.
