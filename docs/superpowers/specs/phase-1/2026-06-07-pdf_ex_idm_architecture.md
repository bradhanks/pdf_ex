# Phase 1 — Lossless Incremental Serializer Core

**Feature:** pdf_ex_idm_architecture
**Parent spec:** `docs/superpowers/specs/2026-06-07-pdf-ex-idm-architecture-design.md`
**Tier:** 1 (committed scope)

## Scope boundary

**In scope** — the byte-exact write path and everything it requires, the foundation every later feature serializes through:
- Extend `PdfEx.Document` with `revision_xref_offset`, `xref_style :: :classic | :stream`, and `dirty_objects :: %{ref_key() => {:update, any()} | :free}` (defaults so the 59 existing tests stay green).
- Capture `revision_xref_offset` (the bootstrapped `startxref`) and detect `xref_style` during `PdfEx.open/1`.
- `PdfEx.COS.PdfString.escape/1` — single home for ISO-32000 literal-string escaping (fix B/DRY).
- `PdfEx.COS.Serializer.serialize_val/1` — strict COS-typed serialization: `%Name{}`, `%LiteralString{}`, `%HexString{}`, `%Reference{}`, `%Stream{}`, map/dict, list, integer, float (`:erlang.float_to_binary/2` `[:compact, decimals: 6]`, no sci-notation), boolean, nil (fix B).
- `PdfEx.XRef.Builder.build_classic_table/1` — contiguity-grouped subsections + type-0 `f` entries for `:free` (fixes F, I).
- `PdfEx.XRef.StreamBuilder.build_xref_stream/3` — packed `<<type::8, offset::32, gen::16>>`, `/W [1 4 2]`, zlib, `/Size = new_size + 1` for the stream object, type-0 entries for `:free` (fixes H, I).
- `PdfEx.Serializer.serialize/2` — incremental-first: no-change short-circuit (fix A), `/Prev = revision_xref_offset` (fix C), xref style matches source (fix D), wrapped in `:telemetry.span([:pdf_ex, :serialize], …)` (rubric §9).

**Deferred** — structural page ops (Phase 2); UIDs + HTML round-trip (Phase 3); content-stream editing, collaboration server (Tier 2); font surgery (Tier 3). Full re-serialization is out of all Tier-1 phases.

## Migrations
None — pure library, no datastore.

## Domain & API
All pure functions in the functional core (rubric §1); no processes in this phase.

- `PdfEx.open/1` (modify) — also sets `revision_xref_offset`, `xref_style`. Detect style by peeking the token at `startxref` with `PdfEx.COS.Lexer.tokenize_next/2`: `{:keyword, :xref}` → `:classic`; `{:number, _}` → `:stream`.
- `PdfEx.COS.PdfString.escape(binary()) :: binary()`.
- `PdfEx.COS.Serializer.serialize_val(any()) :: binary()` — struct clauses ordered before the generic `is_map` clause; `%Name{value: v}` uses `to_string(v)` (value may be atom or binary).
- `PdfEx.XRef.Builder.build_classic_table(%{ref_key() => non_neg_integer() | :free}) :: binary()`.
- `PdfEx.XRef.StreamBuilder.build_xref_stream(offsets, new_obj_id, trailer) :: PdfEx.COS.Stream.t()`.
- `PdfEx.Serializer.serialize(Document.t(), keyword()) :: binary()`.

New COS wrappers `%PdfEx.COS.LiteralString{value}` and `%PdfEx.COS.HexString{value}` are added (the parser may still hand back raw binaries for strings; the serializer's binary fallback treats a bare binary as a literal string with escaping — wrappers are for round-trip precision when constructing dirty objects).

Context boundary: serialization concerns live under `PdfEx.COS.*` / `PdfEx.XRef.*` / `PdfEx.Serializer`; no coupling back into the lazy graph beyond reading `doc.source`, `doc.xref_map`, `doc.trailer`.

## UI & components
None — library.

## Testing criteria (ExUnit; reuse `PdfEx.Support.PdfBuilder`)
- **Round-trip invariant (the gate):** for a `PdfBuilder`-generated classic PDF, `PdfEx.Serializer.serialize(PdfEx.open!(bytes), []) == bytes` (fix A short-circuit).
- **COS serializer unit tests:** each `serialize_val/1` clause — reference → `"N G R"`, name → `"/Foo"`, literal with `()\\` → escaped, list → `[ … ]`, float `1.0` → `"1.0"` (never `1.0e0`), nil/bool.
- **Classic xref builder:** contiguous IDs `{42,0},{43,0}` → one `42 2` subsection; non-contiguous `{12,0},{42,0}` → two subsections; a `:free` entry → `… f ` with bumped gen.
- **Xref-stream builder unit test:** decompress payload (`:zlib.uncompress/1`), assert packed entries and dict `/Size == new_size + 1`, `/Type == %Name{value: "XRef"}`.
- **Single-object incremental update (integration):** mark one object `{:update, value}` dirty, serialize, re-`open/1` the result; assert the modified object resolves to the new value AND an untouched object still resolves (newer-wins via appended xref + `/Prev`).
- **Regression:** all 59 existing tests stay green; `mix format --check-formatted`, `mix compile --warnings-as-errors`, `mix dialyzer` clean.

"Done" = round-trip invariant holds, single-object incremental update re-parses correctly, and the gates above are green.

## Dependencies
None. This is the foundation phase.
