# Changelog

All notable changes to this project are documented here. The format is based on
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project aims
to follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

The engine grew from a parser + structural editor into a full surgery,
projection, and collaboration engine. Unreleased pending a version bump.

### Added

- **Real font metrics** (`PdfEx.Font.Metrics`): parse `/Widths` / `/FirstChar`
  / `/MissingWidth` so glyph positions and run widths use true advances instead
  of the `font_size * 0.6` approximation.
- **Run-level text editing** (`PdfEx.ContentEdit`): `replace_text/3`,
  `delete_glyph/2`, and `run_text/2` — token-span patches with width
  compensation; single-byte fonts and Type0 / **Identity-H** composite fonts
  (`PdfEx.Font.CIDMetrics`, 2-byte decode/re-encode, hex emission).
- **Collaborative OTP shell**: `PdfEx.Session` (open/apply_op/fetch/close),
  `PdfEx.Op` operations, a supervised per-document `DocumentSessionServer`, and
  a `CacheOwner`-held snapshot cache that survives session crashes.
- **Operational transformation** (`PdfEx.OT`): a stable address space and a
  transform matrix so concurrent collaborators' edits preserve intention;
  `Session.submit_op/2` + `version/1`.
- **Semantic HTML + reverse mapping** (`PdfEx.Convert`): `to_html/2`
  `mode: :semantic` (classified `data-uid` blocks), `semantic_ops/3`, and
  `apply_semantic_mutation/3`.
- **Full re-serialization** (`PdfEx.Serializer.serialize/2` `mode: :full`):
  one clean revision (renumbered, references rewritten, single xref) — opt-in,
  not byte-lossless.
- **TrueType subset surgery** (`PdfEx.Font.{TrueType, Surgery}`): glyph-retaining
  subsetting with composite-glyph closure and recomputed checksums.

### Changed

- Internals prefer function-head pattern matching and guards over `cond`/`if`
  conditionals; the functional core stays pure and deterministic.
- `PdfEx.Font.Loader` is the single source of truth for building a font's
  decoder + metrics, used by both extraction and editing.

### Fixed

- Hardened hostile-input paths: indirect `/Length` recursion cycles, unbounded
  xref-stream ranges, non-map `/Root`//`/Pages`, malformed positioning
  operands, content-array nesting depth, CR/LF escaping in re-serialized
  strings, spec-legal real number forms (`.5`, `4.`), huge-float serialization,
  and free-entry generation clamping.

## [0.1.0]

Initial core engine.

### Added

- Lazy dual-AST parser: classic xref tables, PDF 1.5+ xref streams, object
  streams, Flate + PNG-predictor decoding.
- `PdfEx.open/1`, `page_count/1`, `pages/1`, `extract_text/1,2`.
- Structural page editing (`PdfEx.Editor`): insert / delete (lossless free) /
  reorder.
- Stable per-glyph UIDs, visual HTML projection, and position mutation.
- Incremental-first serializer with byte-exact round-trip on unmodified
  documents; xref style matched to the source.
- Real-PDF corpus harness and a deterministic fuzz suite.
