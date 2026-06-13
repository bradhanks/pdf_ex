# Tier 3 — Font Surgery, CID Editing, OT & Re-serialization — Phase Decomposition

**Feature:** pdf_ex_idm_architecture (Tier 3)
**Parent spec:** `docs/superpowers/specs/2026-06-07-pdf-ex-idm-architecture-design.md` (§8 Tier 3)
**Baseline:** Tier 2 complete at `8095be6` (287 tests; corpus + dialyzer 0)

Four independent capabilities of very unequal size. Built on demand; **T3.1 is
the one being implemented now** (user-prioritized 2026-06-13). The rest are
specified at decomposition level and deferred.

## Phase T3.1 — OT transforms for intention-preserving concurrency (`PdfEx.OT`) — **IMPLEMENTED (`8095be6`→ done 2026-06-13)**

Parent spec §8: "OT transforms for intention-preserving concurrency."

Make `PdfEx.Session` safe for concurrent collaborators: two clients editing
from the same base both keep their intent. The technical core is a
**stable address space** that survives the seq-based UID renumbering a text
edit causes. See `docs/superpowers/specs/tier-3/phase-t3.1/`.

## Phase T3.2 — Opt-in full re-serialization (`PdfEx.Serializer`, `mode: :full`) — IMPLEMENTED (2026-06-13)

Parent spec §8: "Opt-in full re-serialization (linearization), explicitly not
byte-lossless." A serializer mode that walks all live objects, renumbers them,
emits one body + one xref + fresh trailer. Reuses `COS.Serializer`. Round-trip
gate is *semantic* (reopen → same page count / extracted text), not byte
equality. Bounded; ~1 phase.

## Phase T3.3 — CID / Identity-H editing — IMPLEMENTED (2026-06-13)

Parent spec §8: "CID / Identity-H editing." Lift binding constraint E for
`/Subtype /Type0` fonts with Identity-H encoding: 2-byte decode/re-encode via
`CIDToGIDMap`, widths from the `/W` array (not `/Widths`), so
`ContentEdit.replace_text` works on composite fonts. Scope to Identity-H
(arbitrary embedded CMaps stay refused). Moderate; ~1–2 phases.

## Phase T3.4 — TrueType subset surgery (`PdfEx.Font.Surgery`) — IMPLEMENTED (2026-06-13; glyph-retaining baseline, CFF + renumbering + PDF integration deferred)

Parent spec §8: "TrueType/CFF subset parse + glyph injection." Parse a
TrueType font program (`head`/`maxp`/`loca`/`glyf`/`cmap`/`hmtx`/`hhea`/`post`)
and emit a subset for a given glyph-id set (composite-glyph closure included).
**CFF/Type2 charstring subsetting is its own multi-session effort and is
explicitly deferred even within T3.4.** Largest phase by far.

## Build order (by value × tractability)

T3.1 (now) → T3.2 → T3.3 → T3.4. Each independently shippable to the same bar
(TDD, dialyzer 0, corpus clean, committed per phase).
