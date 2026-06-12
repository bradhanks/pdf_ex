# CLAUDE.md — Guidance for pdf_ex Development

Reference for development commands, code style, and the architectural philosophy of the native Elixir PDF parsing and surgery engine (`pdf_ex`).

## 1. Build, Test & Quality Commands
* **Fetch Dependencies:** `mix deps.get`
* **Compile Project:** `mix compile`
* **Compile (warnings as errors):** `mix compile --warnings-as-errors`
* **Run Entire Test Suite:** `mix test`
* **Run Specific Test File:** `mix test test/pdf_ex/cos/lexer_test.exs`
* **Run Tests with Trace:** `mix test --trace`
* **Linter / Formatter Check:** `mix format --check-formatted`
* **Auto-format Code:** `mix format`
* **Static Analysis:** `mix dialyzer`

## 2. Core Architectural Philosophy
`pdf_ex` is a **pure-Elixir, lossless PDF surgery engine** (sole runtime dependency: `:telemetry`) conforming to the invariant `serialize(parse(f)) === f` when unmutated.

* **Lazy Dual-AST:** Untouched PDF objects are zero-copy binary references (`{:verbatim, offset, length}`). Only touched objects materialize into structural COS ASTs. Page content streams parse into token-level operator lists; edits patch specific token spans without regenerating untouched graphics state or resource commands.
* **Refc Binary Guard:** Copy small, long-lived terms sliced from large source binaries with `:binary.copy/1` (`PdfEx.Binary.safe_copy/1`) to avoid pinning the whole source and leaking memory.
* **Incremental-First Serialization:** Edits append onto the source as an incremental update. Appended XRef blocks must match the source's native layout (classic XRef tables vs. compressed PDF 1.5+ XRef Streams).
* **Process Isolation:** Independent editing sessions run in supervised GenServers (`PdfEx.DocumentSessionServer`), one per document, owning only the Operation Log and dirty/snapshot state. Hot-read requests bypass the GenServer and run as pure, stateless projections on the caller's process.

## 3. Idiomatic Coding Standards
* **Error Handling:** Never raise for malformed files or edit errors. Return tagged tuples: `{:ok, result}` | `{:error, %PdfEx.Error{reason: atom(), message: String.t()}}`.
* **Atom-Leak Prevention (security):** Never `String.to_atom/1` on strings parsed from untrusted sources (font names, dict keys, xref subsections). Keep external references as binary strings.
* **Float Serialization:** Never emit scientific notation (`1.2e-4`) into output. Use `:erlang.float_to_binary(val, [:compact, decimals: 6])`.
* **ID Mapping:** Never rely on positional indices for dynamic session edits. Use stable parse-time UIDs (`"p_Page_g_Idx"`) for static elements and opaque counter-allocated IDs (`"ins_Counter"`) for inserted elements.

## 4. Spec
The authoritative design lives at `docs/superpowers/specs/2026-06-07-pdf-ex-idm-architecture-design.md`. Implementation follows its Tier 1 → 2 → 3 plan and the binding correctness constraints (A–H) in §11.
