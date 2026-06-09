# PdfEx

A pure-Elixir PDF parsing and surgery engine. No NIFs, no C bindings, no
external binaries — one dependency (`:telemetry`).

PdfEx is built around a **lossless invariant**: `serialize(open(bytes)) == bytes`
for any unmodified document, and edits are appended as PDF incremental updates
so the original bytes are always a byte-for-byte prefix of the output.

## What it does today

- **Parse** real-world PDFs: classic xref tables, PDF 1.5+ xref streams,
  object streams, Flate + PNG predictors — with deliberate leniency for the
  malformed files real producers emit (sloppy xref entry EOLs, mispointed
  `startxref`, junk bytes in content streams).
- **Extract text** with positions, fonts, and ToUnicode/encoding decoding.
- **Edit structure**: insert, delete, and reorder pages
  (`PdfEx.Editor`) — deletions are lossless (objects are freed, never
  destroyed).
- **Move text**: per-glyph stable UIDs, a visual HTML projection
  (`PdfEx.Convert.to_html/2`), and position mutations that token-patch the
  content stream (`PdfEx.Convert.apply_visual_mutation/3`) without
  regenerating anything.
- **Serialize incrementally**: edits append objects + a matching-style xref
  section (classic table or xref stream, whichever the source uses); untouched
  bytes are never rewritten.

```elixir
{:ok, doc} = PdfEx.open(File.read!("report.pdf"))

{:ok, n} = PdfEx.page_count(doc)
{:ok, text} = PdfEx.extract_text(doc)

# Structural surgery — lossless, incremental
{:ok, doc} = PdfEx.Editor.delete_page(doc, 2)
edited_bytes = PdfEx.Serializer.serialize(doc, [])
# byte_size(edited_bytes) > byte_size(original); original is a prefix

# Visual projection with stable per-glyph UIDs
{:ok, html} = PdfEx.Convert.to_html(doc, mode: :visual)

# Move a glyph's span and write back
{:ok, doc} = PdfEx.Convert.apply_visual_mutation(doc, "p_3_g_0", %{x: 120, y: 700})
moved_bytes = PdfEx.Serializer.serialize(doc, [])
```

## Design

- **Lazy dual-AST.** Untouched objects stay as zero-copy binary references;
  only touched objects materialize. Content-stream edits patch token spans
  in place.
- **Pure functional core.** Every API is a pure function over an immutable
  `%PdfEx.Document{}`. Errors are tagged tuples (`{:error, %PdfEx.Error{}}`)
  — malformed input never raises.
- **Hardened against hostile input**: atom-table exhaustion (unknown names
  stay binaries), nesting-depth bombs, circular xref chains, refc binary
  pinning.

## Current limitations (0.1.x)

- **No text *content* editing yet** — glyphs can be moved, not rewritten
  (text replacement with width reflow is the next milestone).
- **No encryption support** — encrypted PDFs return an error.
- Position mutations require **uncompressed content streams** and patch the
  first `/Contents` stream of a page.
- Glyph widths use an approximation (`font_size * 0.6`), not `/Widths`
  metrics.
- CID / composite (2-byte) font editing is out of scope; text extraction
  handles ToUnicode CMaps.
- HTML projection is visual-mode only (semantic mode planned).

## Installation

```elixir
def deps do
  [
    {:pdf_ex, "~> 0.1.0"}
  ]
end
```

## Testing

```sh
mix test                          # unit + integration suite
mix test --include corpus         # also sweep real PDFs in test/fixtures/corpus/
```

The corpus sweep asserts the library's hard invariants against any PDFs you
drop into `test/fixtures/corpus/` (gitignored): open never raises, unmutated
round-trips are byte-identical, and incremental edits re-parse.

## License

MIT — see [LICENSE](LICENSE).
