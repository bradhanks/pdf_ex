# pdf_ex — Lossless PDF Surgery, Lazy Dual-AST, and Collaborative OTP Architecture

**Status:** Design / accepted for planning
**Date:** 2026-06-07
**Scope:** Extends the existing pure-Elixir, zero-dependency `pdf_ex` parser (Phases 1–3 complete) into a full surgical edit, bidirectional HTML, and collaborative-edit engine.

---

## 1. Philosophy & Lossless Invariant

`pdf_ex` is a BEAM-native, **zero-dependency** engine for parsing, surgically modifying, and collaboratively editing PDF files — same philosophy as its companion `iso_media`: lossless block-level surgery on a binary format, pure Elixir, no NIFs, no C.

### The Strict Lossless Round-Trip Invariant

```
PdfEx.serialize(PdfEx.parse(file)) ≡ file        (byte-identical, when unmutated)
```

Achievable only by refusing to re-render. Re-rendering destroys vector paths, form fields, annotations, graphics state, compression boundaries, and structure. Instead:

- **Untouched objects are never re-serialized** — they stay as zero-copy byte-span references into the original file.
- **Edits are append-only** — the default path is a PDF *incremental update*: modified objects + new xref section + new trailer appended to the **unchanged original bytes**. The original is an exact byte prefix of the output.
- **PDF's `/Prev` xref chain is the event log.** Each edit session is one appended revision.

```
                                 [ SOURCE PDF FILE ]
                  ┌───────────────────────┴───────────────────────┐
                  ▼                                                ▼
         [ Structural Edits ]                            [ Content-Stream Edits ]
       (page insert/delete/reorder)                   (glyph movement & replacement)
                  │                                                │
       reconstruct page-tree refs;                  parse target /Contents to AST;
       flag changed parents dirty                   patch token span; mark dirty
                  └───────────────────────┬───────────────────────┘
                                          ▼
                         [ INCREMENTAL-FIRST SERIALIZATION ]
                         - short-circuit if no changes (A)
                         - multi-subsection xref OR xref stream (D,F)
                         - append objects + xref + trailer to source
```

---

## 2. The Lazy Dual-AST

Two distinct ASTs. Conflating them is an error.

1. **COS Object AST** — the object graph (dicts, arrays, streams, references, names, numbers, booleans, null).
2. **Content-Stream Operator AST** — the postfix operator *program* inside a page's `/Contents`.

Both are **domain structs/tuples** — *not* Elixir's `quote`/`Macro` AST. PDF data never flows through the Elixir compiler.

### 2.1 Provenance — how AST and losslessness coexist

```elixir
{:verbatim, offset, length}      # untouched — zero-copy, never re-parsed/re-serialized
{:obj, {id, gen}, cos_value}     # touched — materialized AST, re-serialized on export
```

Only the root-to-edited-node path materializes. Memory is proportional to *edits*, not document size.

### 2.2 COS wrapper structs

Explicit wrappers keep untrusted PDF input separated from native Elixir terms and let the serializer dispatch by type (not by guessing from `is_binary`):

```elixir
defmodule PdfEx.COS.Name,          do: defstruct([:value])   # %Name{value: binary}
defmodule PdfEx.COS.LiteralString, do: defstruct([:value])
defmodule PdfEx.COS.HexString,     do: defstruct([:value])
defmodule PdfEx.COS.Reference,     do: defstruct([:id, :gen])
defmodule PdfEx.COS.Stream,        do: defstruct([:dictionary, :raw_bytes])
```

(Shown compressed; each is its own module with `@type t`.)

### 2.3 Document struct

```elixir
defmodule PdfEx.Model.Document do
  @type ref_key() :: {pos_integer(), non_neg_integer()}
  @type t :: %__MODULE__{
          source: binary(),
          revision_xref_offset: non_neg_integer(),   # parse-time startxref (for /Prev — fix C)
          xref_map: %{ref_key() => {:resolved, non_neg_integer()}},
          xref_style: :classic | :stream,            # style preservation (fix D)
          trailer: map(),
          pages: %{pos_integer() => PdfEx.Model.Page.t()},
          # {:update, value} = modified/new object; :free = deleted (emits a type-0/`f` xref entry) — fix I
          dirty_objects: %{ref_key() => {:update, any()} | :free},
          uid_index: %{binary() => {:glyph, ref_key(), integer(), integer()}}
        }
  defstruct [:source, :revision_xref_offset, :xref_map, :xref_style,
             :trailer, :pages, :dirty_objects, :uid_index]
end
```

### 2.4 Content-Stream AST

`BT /F1 12 Tf 100 700 Td (Hello) Tj ET` →

```elixir
[{:op, :BT, []},
 {:op, :Tf, ["F1", 12]},    # font ref is a BINARY, never an atom (DoS — §12)
 {:op, :Td, [100, 700]},
 {:op, :Tj, ["Hello"]},
 {:op, :ET, []}]
```

Unknown operators (`cm`, `Do`, `m`, `l`, `h`, `S`, `re`, `sh`, …) are preserved as generic `{:op, name, operands}`. No graphics/vector/image/shading data is ever dropped.

---

## 3. Stable UIDs & O(1) Indexing

Dual-ID scheme so collaborative edits never desync:

- **Static (parsed):** positional `"p_1_g_42"` assigned during the first parse pass; read-only, structurally stable.
- **Dynamic (inserted):** opaque counter-allocated `"ins_7"`; inserting upstream never renumbers downstream elements.
- IDs are **opaque tokens** — never re-derived from position after parse (fix G).

`uid_index` gives O(1) lookups, avoiding O(pages × glyphs) scans:

```elixir
doc.uid_index["p_1_g_42"] #=> {:glyph, {5, 0}, 3, 0}  # obj {5,0}, op index 3, glyph 0
```

---

## 4. Content-Stream Patching Engine (`PdfEx.ContentEdit`)

Edits patch the target operator span in place; the stream is never regenerated.

```
[ cm … ] → [ BT /F1 12 Tf ] → [ (Hello) Tj ] → [ ET ] → [ m 10 10 l S ]
                                     │ patch "Hello" → "Elixir"
[ cm … ] → [ BT /F1 12 Tf ] → [ (Elixir) Tj ] → [ ET ] → [ m 10 10 l S ]
```

- **Escaping:** injected text is escaped per ISO 32000-1 (`\`→`\\`, `(`→`\(`, `)`→`\)`) at both patch site and serializer — via a **single shared** `PdfEx.COS.PdfString.escape/1`, not duplicated in each module.
- **Width compensation:** when text length changes, recompute the run's advance width from the font's `/Widths` + `/FirstChar`, and shift subsequent inline positioning so the line doesn't drift.

### 4.1 Encoding scope boundary (fix E)

`Tj`/`TJ` operands are **font-encoded bytes, not UTF-8.** Grapheme indexing is correct only for **single-byte encodings** (WinAnsi, MacRoman, Standard). **CID / Identity-H (2-byte) fonts are out of scope for Tier 2** — the engine must detect them and return `{:error, :cid_editing_unsupported}` rather than corrupt 2-byte codes. Composite-font editing is Tier 3.

```elixir
def patch_text_literal(operators, op_index, glyph_index, new_text) do
  List.update_at(operators, op_index, fn
    {:op, :Tj, [s]}   -> {:op, :Tj, [patch_literal_string(s, glyph_index, new_text)]}
    {:op, :TJ, [arr]} -> {:op, :TJ, [patch_array_string(arr, glyph_index, new_text)]}
    other -> other
  end)
end
```

---

## 5. Bidirectional HTML/CSS (`PdfEx.Convert`)

Two modes off one IDM, both emitting `data-uid` back-refs so HTML→PDF is a *replay of ops against known elements*, not a re-render.

### 5.1 Visual mode

Byte-faithful layout. `y_html = mediabox_height − y_pdf − font_size`.

```html
<span data-uid="p_1_g_42"
      style="position:absolute; left:100.0px; top:92.5px; font-size:12px; font-family:'Font_F1';">E</span>
```

### 5.2 Semantic mode

Y-band row clustering + horizontal-gap/column detection (extends Phase-4 layout) consolidate runs into `<h*>`, `<p>`, `<li>`, `<table>` with reading order across columns. Heuristic; rotated text/superscripts best-effort.

### 5.3 Reverse mapping (HTML → PDF)

- **Visual mutation:** a repositioned span maps by `data-uid` to its `%Glyph{}`; `:x`/`:y` and text matrix update → an `%Op{}`.
- **Semantic mutation:** edited text run → string-diff alignment over the glyph sequence; replace mutated glyphs, update widths from the font metric map, shift subsequent offsets.

---

## 6. Collaborative OTP Shell (`PdfEx.Process`)

Read/write separation. Functional core stays pure; the GenServer is the only stateful shell (§1, §3).

```
        Collaborators / Channels
          │ read (pure)          │ write (command)
          ▼                      ▼
   [ local projection ]   [ DocumentSessionServer ]  ← one per doc (Registry + DynamicSupervisor)
          ▲ bypasses             │ owns OpLog + dirty/snapshot
          └────── [ :pdf_ex_document_cache ETS ] ◄────┘
```

- **One GenServer per document** via `Registry`, under a `DynamicSupervisor`, `restart: :transient`, deliberate restart intensity. Legitimate write coordination, not a hot-read bottleneck.
- **The snapshot cache is owned by a dedicated `PdfEx.CacheOwner`, not the session (fix J).** A `:permanent` supervised process creates the cache table (`:public, read_concurrency: true`) so a session crash does **not** take the snapshot down with it — the restarted session reads its snapshot back and replays nothing. Per-document tables (keyed by doc id) avoid cross-session contention and a single point of failure; the session only owns its `OpLog`/`dirty_set`. (Alternatively, set `:ets` `heir` to the owner.)
- **Reads bypass the server** — pure projections on the caller's process, reading the snapshot from the owner-held ETS or slicing the source binary directly. Large refc binaries are shared by reference, not copied across processes. Reads are eventually-consistent against in-flight writes (atomic per-key insert ⇒ no torn reads); the editing client gets read-your-writes by routing through the server.
- **Writes are server-authoritative and sequential** — the single process gives total order: consistent, though **not** intention-preserving across truly concurrent edits. This is the explicit v1; OT transforms are Tier 3.
- **Operations are plain structs** (`%Op.MoveGlyph{}`, `%Op.UpdateText{}`, `%Op.DeleteGlyph{}`). **No Jason dependency** — wire encoding is the consumer's job.
- **Observability:** the write path wraps `apply_op` in `:telemetry.span([:pdf_ex, :session, :apply], …)` so consumers get latency/error signals without instrumenting internals (rubric §9).
- **Durability note:** `op_history` lives in GenServer state and is lost on crash; the restarted session recovers the document from the owner-held snapshot but **undo history is not guaranteed across a crash**. A load step seeds the cache before any read.

```elixir
defmodule PdfEx.DocumentSessionServer do
  use GenServer, restart: :transient

  def apply_operation(doc_id, op), do: GenServer.call(via(doc_id), {:apply, op})
  defp via(id), do: {:via, Registry, {PdfEx.SessionRegistry, id}}

  @impl true
  def handle_call({:apply, op}, _from, state) do
    with {:ok, doc} <- fetch_projection(state.document_id),     # read bypasses are pure
         {:ok, updated} <- PdfEx.Model.Operation.apply_op(doc, op) do
      :ets.insert(:pdf_ex_document_cache, {state.document_id, updated})
      {:reply, {:ok, op}, %{state | op_history: [op | state.op_history],
                                    dirty_set: updated.dirty_objects}}
    else
      {:error, _} = err -> {:reply, err, state}
    end
  end
end
```

---

## 7. Incremental-First Serializer (`PdfEx.Serializer`)

```
[ ORIGINAL BYTES (verbatim) ] ++ [ DIRTY OBJECTS ] ++ [ INCREMENTAL XREF | XREF STREAM ] ++ [ TRAILER /Prev ]
```

### 7.1 No-change short-circuit (fix A — the invariant in code)

```elixir
def serialize(%Document{dirty_objects: d} = doc, _opts) when map_size(d) == 0, do: doc.source
```

### 7.2 Strict COS-typed serialization (fix B)

Dispatch by struct type — the trailer can't be emitted without Reference and List clauses (`/Root` is a reference, `/ID` is an array):

```elixir
def serialize_val(%Name{value: v}),          do: "/" <> to_string(v)   # value may be atom or binary
def serialize_val(%LiteralString{value: v}),  do: "(" <> PdfString.escape(v) <> ")"
def serialize_val(%HexString{value: v}),      do: "<" <> v <> ">"
def serialize_val(%Reference{id: id, gen: g}), do: "#{id} #{g} R"
def serialize_val(%Stream{dictionary: d, raw_bytes: r}),
  do: serialize_val(d) <> "\nstream\n" <> r <> "\nendstream"
def serialize_val(m) when is_map(m),
  do: "<< " <> Enum.map_join(m, " ", fn {k, v} -> "/#{k} #{serialize_val(v)}" end) <> " >>"
def serialize_val(l) when is_list(l), do: "[" <> Enum.map_join(l, " ", &serialize_val/1) <> "]"
def serialize_val(i) when is_integer(i), do: Integer.to_string(i)
def serialize_val(f) when is_float(f),   do: :erlang.float_to_binary(f, [:compact, decimals: 6])
def serialize_val(true),  do: "true"
def serialize_val(false), do: "false"
def serialize_val(nil),   do: "null"
```

### 7.3 Multi-subsection xref grouped by contiguity (fix F)

Group scattered object IDs into subsections by contiguous run (`id == prev + 1`, same gen) — `chunk_by(id)` (IDs unique) never produces a multi-entry subsection.

```
xref
12 1
0000245890 00000 n
42 2
0000246012 00000 n
0000246234 00000 n
```

### 7.4 Xref *style* must match the source (fix D)

Classic source → append classic `xref` + `trailer`. Xref-stream source (PDF 1.5+, handled by `XRef.StreamParser`) → append a compressed xref *stream* object (+ hybrid handling). Appending a classic table onto an xref-stream-only doc is non-conformant.

### 7.5 Trailer (fix C)

- **`/Prev`** = `doc.revision_xref_offset` (the startxref this revision was parsed from, via `XRef.Bootstrap`). Never reuse the loaded trailer's own `:Prev`.
- **`/Size`** — classic branch: `max(original_size, highest_new_id + 1)`. **Xref-stream branch (fix H):** the xref stream object itself takes id `new_size` and becomes the highest object, so its dict's `/Size` must be **`new_size + 1`**, not `new_size`. The classic branch adds no object and stays `new_size`.
- **`/Root`** = catalog reference, carried forward.

### 7.6 Free (deleted) objects (fix I)

A `dirty_objects` value of `:free` represents a deleted object (e.g. an orphaned page after deletion). Both builders emit a **type-0 free entry** for it, with the generation bumped by 1 so the slot can be safely reused later:
- classic: `0000000000 NNNNN f ` (next-free pointer `0`, bumped gen),
- xref stream: `<<0::8, 0::32, (gen + 1)::16>>`.

This keeps deletion lossless under the same incremental-append path — no object bytes are rewritten; the freed object simply becomes unreachable via the newest xref.

### 7.7 Builders

`PdfEx.XRef.Builder.build_classic_table/1` implements the contiguity chunking (and type-0 entries for frees). `PdfEx.XRef.StreamBuilder.build_xref_stream/3` packs `<<type::8, offset::32, gen::16>>` entries (`/W [1 4 2]`), zlib-compresses, and emits `/Type /XRef`, `/Index`, `/W`, `/Length`, `/Filter`, `/Size (= new_size + 1)`, `/Prev`, `/Root`. `PdfEx.Serializer.serialize/2` wraps the whole emit in `:telemetry.span([:pdf_ex, :serialize], …)` (rubric §9). **Limit:** the 4-byte offset field caps supported files at 4 GB (documented).

---

## 8. Three-Tier Scope

### Tier 1 — Core AST Engine & Incremental Surgery
- Lazy COS AST with `{:verbatim, offset, length}` passthrough.
- Parse-time stable UIDs + `uid_index`; `revision_xref_offset` + `xref_style` capture at parse.
- Incremental serializer with fixes A, B, C, D, F, H, I.
- Structural ops: page insert / delete / reorder (mutate `/Pages` `/Kids`, mark dirty; deletion uses the `:free` path — fix I).
- Glyph position/move + visual HTML round-trip with `data-uid`.

### Tier 2 — Text Editing & Collaboration
- Content-stream token parser; operator-level text patching with escaping (E: single-byte only, CID refused).
- Font-width compensation from `/Widths`.
- `DocumentSessionServer` per doc (Registry + DynamicSupervisor); server-authoritative sequential ops; element locks; semantic HTML.

### Tier 3 — Font Surgery & Re-serialization
- TrueType/CFF subset parse + glyph injection.
- CID / Identity-H editing.
- OT transforms for intention-preserving concurrency.
- Opt-in full re-serialization (linearization), explicitly not byte-lossless.

---

## 9. Module Map

```
PdfEx.Model.{Document, Page, Glyph}   — IDM structs; binary font refs; opaque UIDs
PdfEx.COS.{Name, LiteralString, HexString, Reference, Stream}  — typed COS wrappers
PdfEx.COS.PdfString                   — single home for ISO-32000 string escaping (DRY)
PdfEx.COS.Serializer                  — strict COS-typed serialization (fix B)
PdfEx.Lazy                            — COS AST; verbatim byte-span leaves
PdfEx.OpLog                           — append-only %Op{} stream; undo/replay
PdfEx.ContentEdit                     — operator AST; patch-in-place; escaping; width comp
PdfEx.Layout                          — pure reflow/retypesetting (extends Phase-4)
PdfEx.Font.Surgery                    — TrueType/CFF subset + glyph injection (Tier 3)
PdfEx.Convert                         — IDM ↔ HTML, visual + semantic, data-uid
PdfEx.Serializer                      — incremental-first (default); full (opt-in)
PdfEx.XRef.{Builder, StreamBuilder}   — classic table + xref-stream emitters
PdfEx.{DocumentSessionServer, SessionRegistry, CacheOwner}  — OTP shell (CacheOwner owns the snapshot ETS — fix J)

# Foundation (Phases 1–3): PdfEx, Document, COS.{Lexer, Parser}, XRef.*, Resolver,
# ObjectStream, Filter.{FlateDecode, Predictor}, Font.{CMap, Decoder}, Binary
```

---

## 10. Rubric Alignment (Elixir/OTP)

- **§1** core (parse/patch/convert/serialize) is pure; only `DocumentSessionServer` is stateful.
- **§3** one GenServer per doc for write coordination only; reads bypass; Registry + DynamicSupervisor; deliberate restart intensity; the snapshot ETS is owned by a dedicated `CacheOwner`, not the session (fix J).
- **§7** DRY — string escaping lives once in `PdfEx.COS.PdfString`, reused by `ContentEdit` and `COS.Serializer`.
- **§8** zero deps preserved — no Jason; `:zlib` (OTP) for Flate.
- **§9** `:telemetry.span` on `serialize/2` and the session write path so consumers observe latency/errors.
- **§12** font/dict names stay **binaries** — never `String.to_atom` on PDF input; recursion-depth and size guards on the lazy parser (Phase-5 carryover).

---

## 11. Binding correctness constraints (A–J)

- **A** — zero-dirty `serialize` returns `source` verbatim.
- **B** — COS-typed serialization incl. references, arrays, escaping (trailer blocker).
- **C** — `/Prev` = `revision_xref_offset` via `XRef.Bootstrap`; never the old `:Prev`.
- **D** — incremental xref style matches source (classic vs stream; hybrid).
- **E** — Tier 2 text editing single-byte-encoding only; CID returns `{:error, :cid_editing_unsupported}`.
- **F** — multi-subsection xref grouped by contiguous runs.
- **G** — UIDs opaque; insertions counter-allocated, never positionally recomputed.
- **H** — xref-stream branch `/Size` = `new_size + 1` (the stream object is the new highest); classic branch stays `new_size`.
- **I** — `dirty_objects` values are `{:update, value} | :free`; `:free` emits a type-0 xref entry with bumped generation (lossless deletion).
- **J** — the snapshot ETS is owned by a dedicated `PdfEx.CacheOwner` (or via `:ets` `heir`), never by the session GenServer, so a session crash never destroys the snapshot it recovers from; prefer per-document tables.

### Non-blocking notes
- Snapshot-in-ETS, not pure op-log replay; `op_history` lost on crash; load step seeds the cache.
- 4-byte xref-stream offset field caps files at 4 GB.
- An incremental update **de-linearizes** the output (a previously linearized/"fast web view" PDF is no longer linearized after append). Acceptable; full re-linearization is Tier 3.
- A **hybrid-reference** file (classic trailer + `/XRefStm`) is detected as `:classic` at `startxref`, so appending a classic section is conformant — intentional, not a bug.
- An edited object that previously lived in an **object stream** (`/ObjStm`) is appended as an uncompressed top-level object; the newest xref shadows the stale compressed copy (newer-wins). Intentional promotion, not duplication.
