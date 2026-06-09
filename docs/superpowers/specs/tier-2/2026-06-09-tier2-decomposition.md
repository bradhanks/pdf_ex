# Tier 2 — Text Editing & Collaboration — Phase Decomposition

**Feature:** pdf_ex_idm_architecture (Tier 2)
**Parent spec:** `docs/superpowers/specs/2026-06-07-pdf-ex-idm-architecture-design.md` (§4, §5.2–5.3, §6; constraint E)
**Baseline:** Tier 1 complete at `v0.1.0` — lossless serializer, page ops, UIDs, visual HTML + position mutation, real-PDF corpus harness.

Three phases, each independently shippable; T2.1 → T2.2 → T2.3 in dependency order.

## Phase T2.1 — Content text editing with width compensation (`PdfEx.ContentEdit`)

Parent spec §4. The core Tier 2 capability: replace glyph text, not just move it.

- Real font metrics: parse `/Widths` + `/FirstChar` (and `/MissingWidth`) into a
  per-font metric map; replace the `font_size * 0.6` approximation in the
  interpreter/glyph layer (improves visual HTML fidelity too).
- `PdfEx.ContentEdit.replace_text(doc, uid, new_text)`:
  token-patch the `Tj`/`TJ` string operand (escaping via the shared
  `PdfEx.COS.PdfString.escape/1`), then **width compensation** — recompute the
  run's advance from metrics and patch subsequent inline positioning ops so
  the rest of the line doesn't drift.
- Constraint E (binding): single-byte encodings only (WinAnsi/MacRoman/
  Standard). Detect CID/Identity-H fonts (`/Subtype /Type0` or 2-byte CMaps)
  and return `{:error, :cid_editing_unsupported}` — never corrupt 2-byte codes.
- Round-trip gate: replace "Hello"→"Elixir", serialize, re-open, re-extract;
  assert new text + unmoved following spans; only the one `/Contents` dirty.

## Phase T2.2 — Collaborative OTP shell (`PdfEx.Process`)

Parent spec §6. First stateful code in the library.

- `PdfEx.CacheOwner` (`:permanent`): owns the public ETS snapshot cache so a
  session crash never loses the snapshot (fix J).
- `PdfEx.DocumentSessionServer` (`:transient`, one per doc via `Registry` +
  `DynamicSupervisor`): owns OpLog + dirty set; writes are serialized calls
  wrapped in `:telemetry.span([:pdf_ex, :session, :apply], …)`.
- Ops as plain structs: `%Op.MoveGlyph{}`, `%Op.UpdateText{}`,
  `%Op.DeleteGlyph{}` — applied via the pure Tier 1/T2.1 functions. No Jason.
- Reads bypass the server (pure projections off the ETS snapshot).
- Crash-recovery test: kill the session, assert the snapshot survives and a
  restarted session reads it back (undo history documented as lost).

## Phase T2.3 — Semantic HTML + reverse text mapping

Parent spec §5.2–5.3.

- Semantic mode for `Convert.to_html/2`: y-band row clustering + gap/column
  detection over the existing Layout pass → `<h*>`, `<p>`, `<li>` with
  `data-uid` ranges; heuristic, best-effort for rotated text.
- Reverse semantic mutation: edited text run → string-diff alignment against
  the glyph sequence → `Op.UpdateText` per changed span (delegates to T2.1).

## Out of scope (Tier 3)

Composite/CID font editing, font subset surgery, OT transforms for
intention-preserving concurrent edits, full re-serialization mode.
