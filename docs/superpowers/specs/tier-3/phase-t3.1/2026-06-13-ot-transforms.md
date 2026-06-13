# Phase T3.1 — OT Transforms for Intention-Preserving Concurrency

**Feature:** pdf_ex_idm_architecture (Tier 3)
**Parent spec:** `docs/superpowers/specs/2026-06-07-pdf-ex-idm-architecture-design.md` (§6, §8)
**Decomposition:** `docs/superpowers/specs/tier-3/2026-06-13-tier3-decomposition.md`
**Status:** IMPLEMENTED (2026-06-13) — stable Addr space + transform matrix + `Session.submit_op/2`/`version/1`; concurrent different-run edits both survive order-independently, same-run resolves deterministically (LWW / delete idx-shift); 304 tests + corpus + dialyzer 0. Plan: `docs/superpowers/plans/2026-06-13-phase-t3.1-ot-transforms.md`.
**Baseline:** Tier 2 at `8095be6` (287 tests; corpus + dialyzer 0)

## Problem & key insight

T2.2 sessions are server-authoritative and sequential: total order, but **not
intention-preserving**. Two collaborators editing from the same base both
address glyphs by opaque UID (`"p_<page>_g_<seq>"`). A text edit changes a
run's glyph count, which renumbers the seq-based UIDs of every glyph *after*
the edited run. So if client B's op references a UID that client A's
concurrent edit renumbered, naive application mis-targets or fails.

**Key insight (the whole phase rests on this):** there is a *stable* address
that text edits do NOT shift. `ContentEdit.replace_text` / `delete_glyph` keep
the show-op **count** constant (a `Tj` stays exactly one show op). Therefore a
run's `op_index` (its ordinal among show ops) never changes. The only thing a
concurrent edit shifts is `glyph_idx` *within the same run* when a glyph before
it is deleted. So:

- Address = `{contents_ref, op_index, glyph_idx}` (`PdfEx.OT.Addr`).
- Edits to **different runs commute completely** — no transform needed; the
  address is fully stable.
- Edits to the **same run** are the only genuine conflicts, resolved
  deterministically (below).

This makes the transform small and correct, and sidesteps per-version document
snapshots entirely: a client resolves its UID to an `Addr` at its base
version, the server transforms the `Addr`-based op against concurrent ops, then
re-resolves the (possibly shifted) `Addr` back to the *current* UID at apply.

## Scope boundary

**In scope:**

1. **`PdfEx.OT.Addr`** + `address(doc, uid) :: {:ok, Addr.t()} | {:error, _}`
   (UID → stable addr) and `resolve(doc, Addr.t()) :: {:ok, uid} | {:error,
   :addr_unresolvable}` (addr → current UID via the re-indexed doc's
   `uid_index` reverse lookup).
2. **`PdfEx.OT.Pending`** — an op in addr space: `%{kind: :move | :update |
   :delete, addr, base_version, x, y, text}`. `pending(doc, op, base_version)`
   builds one from a `PdfEx.Op` struct; `materialize(doc, pending) :: {:ok,
   PdfEx.Op.t()} | {:error, _}` resolves it back to a concrete op.
3. **`PdfEx.OT.transform(pending_b, pending_a) :: {:ok, Pending.t()} | :noop`**
   — transform `b` to apply *after* the already-applied concurrent `a` (same
   base). Plus `transform_against(pending, [applied_pendings]) :: {:ok,
   Pending.t()} | :noop`.
4. **Session OT path:** `Session.version(doc_id) :: non_neg_integer()`,
   `Session.submit_op(doc_id, pending) :: {:ok, PdfEx.Op.t() | :noop,
   new_version}`. The server keeps `version` + a `log` of applied pendings;
   `submit_op` transforms the incoming pending against ops applied since its
   `base_version`, then applies the survivor via `materialize` + `Op.apply_op`.

**Deferred:** TP2 / convergence proof for >2 concurrent same-run edits (we
guarantee determinism + TP1-style intention preservation for the documented
cases); transforms across structural page ops (Tier 1 ops aren't collaborative
yet); merging two whole-run `UpdateText`s into one (declared LWW). Mixing the
direct `apply_op/2` path with `submit_op/1` on one session is unsupported (OT
clients use `submit_op` consistently).

## Transform matrix (locked)

`a` applied first; transform `b`. `rk` = run key `{contents_ref, op_index}`.

- `rk(a) ≠ rk(b)` → `{:ok, b}` (independent / commute).
- `rk(a) = rk(b)`:
  - `a = :update` (whole-run rewrite): `b` → `:noop` for any kind (LWW: `a`
    wins the run; `b`'s glyph-level intent is subsumed by the rewrite).
  - `a = :delete`:
    - `b = :update` → `{:ok, b}` (whole-run rewrite supersedes a glyph delete).
    - `b = :delete`: same `glyph_idx` → `:noop`; `b.idx > a.idx` → `{:ok, b}`
      with `glyph_idx - 1`; else `{:ok, b}`.
    - `b = :move`: same `glyph_idx` → `:noop` (moved glyph deleted); `b.idx >
      a.idx` → `{:ok, b}` with `glyph_idx - 1`; else `{:ok, b}`.
  - `a = :move` (position only; no count/idx change) → `{:ok, b}` unchanged for
    any `b` (two moves of the same glyph ⇒ last-applied `b` wins = LWW).

`:update` pendings carry `glyph_idx = 0` (run-level; only `op_index` matters).

## Domain & API

```
PdfEx.OT.Addr        :: %{contents_ref: {pos_integer, non_neg_integer},
                          op_index: non_neg_integer, glyph_idx: non_neg_integer}
PdfEx.OT.Pending     :: %{kind, addr, base_version, x, y, text}
PdfEx.OT.address/2, resolve/2, pending/3, materialize/2, transform/2, transform_against/2
PdfEx.Session.version/1, submit_op/2
```

`submit_op` returns `{:ok, :noop, version}` when the transform drops the op
(no state change), or `{:ok, applied_op, new_version}` on success.

## Testing criteria (ExUnit)

- **Addressing round-trip:** `address(doc, uid)` then `resolve(doc, addr)`
  returns the same uid; resolving an addr after an *earlier-run* edit returns
  the renumbered current uid for the same glyph.
- **transform/2 matrix:** a unit test per row (different-run commute; update-vs-*
  → noop; delete-vs-delete idx shift / same-idx noop; delete-vs-update keeps
  update; move-vs-* keeps b).
- **Intention preservation (the gate):** two pendings built from the same base
  (`version 0`) editing *different* runs; submit both; assert both edits are in
  the final extracted text (order-independent) and `version == 2`.
- **Same-run conflict:** two `:update` pendings on the same run from base 0;
  first applies, second returns `{:ok, :noop, _}`; final text = first's.
- **Delete idx shift:** deleting glyph 0 of a run, then a concurrent delete of
  glyph 2 (base 0) lands on the correct (shifted) glyph.
- Gates: format / warnings-as-errors / dialyzer 0 / full suite / corpus clean.

"Done" = concurrent different-run edits both survive through `submit_op`
regardless of order, same-run conflicts resolve deterministically, and the
stable-address layer re-resolves UIDs correctly across the renumbering a
concurrent edit causes.

## Dependencies

T2.1 (`ContentEdit`), T2.2 (`PdfEx.Op`, `Session`, `DocumentSessionServer`),
Phase 3 (`Glyphs`, `uid_index`).
