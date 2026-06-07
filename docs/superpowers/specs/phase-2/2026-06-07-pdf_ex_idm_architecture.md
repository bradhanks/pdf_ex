# Phase 2 — Structural Page Operations

**Feature:** pdf_ex_idm_architecture
**Parent spec:** `docs/superpowers/specs/2026-06-07-pdf-ex-idm-architecture-design.md`
**Tier:** 1 (committed scope)

## Scope boundary

**In scope** — document-level structural surgery that exercises Phase 1's serializer:
- Insert, delete, and reorder pages by mutating the page tree (`/Pages` node `/Kids` array and `/Count`), marking the affected page-tree nodes `{:update, _}` and orphaned page objects `:free`.
- Page-tree navigation helpers that resolve the `/Pages` → `/Kids` hierarchy to a flat ordered page list and back.
- A small `PdfEx.Editor` API returning a mutated `%Document{}` with the right `dirty_objects` deltas; export is Phase 1's `Serializer.serialize/2`.

**Deferred** — content-stream / glyph editing (Tier 2); UIDs + HTML (Phase 3). No content streams are touched in this phase; only object references and page-tree dictionaries.

## Migrations
None — pure library, no datastore.

## Domain & API
Pure functions over `%Document{}` (rubric §1); no processes.

- `PdfEx.Editor.delete_page(Document.t(), page_index :: pos_integer()) :: {:ok, Document.t()} | {:error, Error.t()}` — removes the `/Kids` entry, decrements `/Count` on every ancestor `/Pages` node up the tree, marks those nodes `{:update, _}`, and marks the now-orphaned page object `:free` (lossless deletion via fix I).
- `PdfEx.Editor.insert_page(Document.t(), at :: pos_integer(), page_ref) :: {:ok, Document.t()} | {:error, Error.t()}`.
- `PdfEx.Editor.reorder_pages(Document.t(), [pos_integer()]) :: {:ok, Document.t()} | {:error, Error.t()}` — permutation of existing page indices; rewrites one or more `/Kids` arrays only.
- Helpers (likely extending the existing `PdfEx.PageTree`): resolve ordered page-object refs, find a page's parent `/Pages` node, and the ancestor chain for `/Count` updates.

Context boundary: `PdfEx.Editor` orchestrates; page-tree traversal stays in `PdfEx.PageTree`; serialization stays in Phase 1 modules. Cross-module references are by `ref_key`, never by mutating shared structs in place.

## UI & components
None — library.

## Testing criteria (ExUnit; reuse `PdfEx.Support.PdfBuilder`)
- Build a multi-page (e.g. 3-page) classic PDF with `PdfBuilder`.
- **Delete:** `delete_page(doc, 2)` then `serialize/2`; re-`open/1`; assert `page_count == 2`, remaining pages resolve, the deleted page object has a type-0/`f` xref entry, and the original bytes remain a prefix (incremental append).
- **Insert:** insert a page at index 1; re-parse; assert `page_count == 4` and order is correct.
- **Reorder:** `reorder_pages(doc, [3,1,2])`; re-parse; assert page order matches the permutation and `/Count` is unchanged.
- **Ancestor `/Count`:** with a nested `/Pages` tree (two levels), assert every ancestor's `/Count` is correct after delete/insert.
- **Round-trip preservation:** non-page objects (fonts, content streams) are byte-identical in the re-parsed output (only page-tree nodes are dirty).
- Gates: `mix format --check-formatted`, `mix compile --warnings-as-errors`, `mix dialyzer`, full suite green.

"Done" = insert/delete/reorder produce valid re-parseable PDFs with correct page order and `/Count`, deletion is lossless (type-0 free), and untouched objects are byte-preserved.

## Dependencies
**Phase 1** — requires `dirty_objects` `{:update,_} | :free` contract, the `:free` type-0 xref path (fix I), and `PdfEx.Serializer.serialize/2`.
