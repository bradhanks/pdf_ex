# Phase 3 — Stable UIDs & Visual HTML Round-Trip

**Feature:** pdf_ex_idm_architecture
**Parent spec:** `docs/superpowers/specs/2026-06-07-pdf-ex-idm-architecture-design.md`
**Tier:** 1 (committed scope)

## Scope boundary

**In scope** — the projection layer and the visual round-trip:
- Stable parse-time UIDs for positioned glyphs (`"p_<page>_g_<idx>"`, opaque; fix G) and a `uid_index` for O(1) lookup, built during page content interpretation (extends existing `PdfEx.Content.Interpreter` / `PdfEx.Content.Layout`).
- A positioned `%PdfEx.Model.Glyph{}` IDM per page (id, char, char_code, font_ref as **binary**, font_size, x, y).
- `PdfEx.Convert.to_html(doc, mode: :visual)` — absolute-positioned `<span data-uid=…>` per glyph; `y_html = mediabox_height − y_pdf − font_size`.
- Reverse map for **visual** mutations only: a repositioned `data-uid` span → update that glyph's `:x`/`:y` → an `%Op{}` → existing dirty-object/serialize path (Phase 1).

**Deferred** — semantic HTML mode, content-stream *text* replacement, font-width reflow, CID handling, and the collaboration server are all Tier 2 (separate epic). This phase does **not** edit glyph *text* — only position — so it stays within single-byte-safe, encoding-agnostic territory.

## Migrations
None — pure library, no datastore.

## Domain & API
Pure functions (rubric §1); no processes (the OTP session server is Tier 2).

- UID allocation during interpretation: each `Tj`/`TJ`-emitted positioned glyph gets a sequential opaque id at first parse; `doc.uid_index[uid] :: {:glyph, ref_key(), op_index, glyph_index}`.
- `PdfEx.Convert.to_html(Document.t(), keyword()) :: {:ok, binary()} | {:error, Error.t()}` (`mode: :visual`).
- `PdfEx.Convert.apply_visual_mutation(Document.t(), uid :: binary(), %{x: number(), y: number()}) :: {:ok, Document.t()} | {:error, Error.t()}` — looks up via `uid_index`, patches the glyph's position in the content-stream operator AST (the `Td`/`Tm` operands for that span), marks the page's `/Contents` object `{:update, _}`. Patch-in-place; no regeneration.

Context boundary: glyph model + UIDs live in `PdfEx.Model.Glyph` / interpreter; HTML emission in `PdfEx.Convert`; the write-back reuses Phase 1's serializer. Escaping reuses `PdfEx.COS.PdfString` (no duplication, rubric §7).

## UI & components
None — emits an HTML **string** for the consumer; pdf_ex hosts no web layer.

## Testing criteria (ExUnit; reuse `PdfEx.Support.PdfBuilder`)
- **UID stability:** parse a glyph-bearing PDF twice; assert identical `uid_index` keys; assert a deletion/insertion upstream (via Phase 2) does not renumber existing UIDs.
- **Visual HTML:** `to_html(doc, mode: :visual)` contains one `data-uid` span per glyph with `left`/`top` matching the coordinate transform within tolerance.
- **Round-trip (the gate):** `apply_visual_mutation(doc, uid, %{x: x+5, y: y})` → `serialize/2` → re-`open/1` → re-extract that glyph; assert its new position is reflected AND every other glyph/stream byte is unchanged (only the one `/Contents` object dirty).
- **No-op safety:** applying a mutation equal to current position leaves `dirty_objects` empty ⇒ serialize short-circuits to `source` (fix A).
- Gates: `mix format --check-formatted`, `mix compile --warnings-as-errors`, `mix dialyzer`, full suite green.

"Done" = stable UIDs survive re-parse and structural edits, visual HTML carries faithful `data-uid` positions, and a position mutation round-trips byte-minimally back to a valid PDF.

## Dependencies
**Phase 1** — visual mutation write-back uses `dirty_objects` + `Serializer.serialize/2`.
Soft on **Phase 2** — UID-stability-under-structural-edit test references page ops, but the HTML/position path itself does not require Phase 2.
