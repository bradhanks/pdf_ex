# Phase 3 — Stable UIDs & Visual HTML Round-Trip — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Stable per-glyph UIDs built at interpretation time, a visual-mode HTML projection (`<span data-uid=…>` per glyph), and a position-only visual mutation that token-patches the content stream and round-trips through Phase 1's serializer.

**Architecture:** Pure functions, lazy projection: `open/1` stays cheap; `PdfEx.Glyphs.index/1` builds `doc.glyphs` + `doc.uid_index` on demand by replaying each page's content stream through the existing Interpreter (extended to emit per-glyph records with show-op ordinals). Mutations never regenerate streams — `PdfEx.Content.Tokens.parse_ops/1` records byte regions per operator, and `apply_visual_mutation` splices new `Td`/`TD`/`Tm` operands into the source bytes, marking only that `/Contents` object dirty.

**Tech Stack:** Elixir, ExUnit + `PdfEx.Support.PdfBuilder`. No new deps.

**Spec:** `docs/superpowers/specs/phase-3/2026-06-07-pdf_ex_idm_architecture.md`.

**Design decisions (locked in here; don't relitigate mid-task):**
- **UIDs use the page *object id*, not the page position:** `"p_<page_obj_id>_g_<seq>"`. The spec's UID is opaque (fix G); keying on object id is what makes UIDs survive Phase 2 structural edits (deleting page 1 must not renumber page 2's glyphs).
- **`uid_index` value shape:** `{:glyph, contents_ref_key, show_op_index, glyph_index_in_op}` — `show_op_index` counts show operators (`Tj`/`TJ`/`'`/`"`) in content-stream order, 0-based; `glyph_index_in_op` is the character ordinal within that show op.
- **Mutation granularity is the span:** moving a glyph patches the nearest *preceding* positioning operator (`Td`, `TD`, or `Tm`) of its show op by the glyph's (dx, dy). Glyphs inside the same span move together (PDF has no per-glyph position). The integration fixture uses one glyph per span so assertions are exact.
- **Documented limitations** (return `{:error, %Error{}}`, never wrong output): compressed (`/Filter`) content streams are not patchable in Phase 3; a span whose position comes only from `T*`/leading (no `Td`/`TD`/`Tm` precedes it in the same BT block) is `:unpatchable`; rotated/scaled text matrices get the delta applied to the translation components only (fixture matrices are unscaled). Multi-`/Contents` pages index only the first stream.
- Width model stays the interpreter's existing approximation (`char_width = font_size * 0.6`); glyph `i` in a run sits at `x + i * char_width`. HTML `y` transform: `y_html = mediabox_height − y_pdf − font_size`.

---

## File structure

- Create: `lib/pdf_ex/model/glyph.ex` — the positioned-glyph IDM struct.
- Modify: `lib/pdf_ex/content/interpreter.ex` — per-glyph emission + show-op ordinals (additive; `interpret/3` behavior unchanged).
- Modify: `lib/pdf_ex/document.ex` — add `glyphs`, `uid_index` (lazy, default `nil`).
- Create: `lib/pdf_ex/content/tokens.ex` — operator list with byte regions (`parse_ops/1`).
- Create: `lib/pdf_ex/glyphs.ex` — `index/1` builds `doc.glyphs` + `doc.uid_index`.
- Create: `lib/pdf_ex/convert.ex` — `to_html/2`, `apply_visual_mutation/3`.
- Modify: `test/support/pdf_fixtures.ex` — glyph-bearing fixtures.
- Tests mirror each under `test/pdf_ex/...`.

---

### Task 1: Model.Glyph + interpreter glyph emission

**Files:**
- Create: `lib/pdf_ex/model/glyph.ex`
- Modify: `lib/pdf_ex/content/interpreter.ex`
- Modify: `test/support/pdf_fixtures.ex`
- Test: `test/pdf_ex/content/glyph_emission_test.exs`

- [ ] **Step 1: Add the glyph fixture to PdfFixtures**

Append to `test/support/pdf_fixtures.ex` (inside the module):

```elixir
  @doc """
  One page, two single-glyph spans with independent positioning:
  "A" at (10, 20) via Td, "B" at (40, 20) via absolute Tm. Font F1 is a
  plain Type1 with no ToUnicode, so bytes decode as themselves.
  Objects: catalog(1), pages(2), page(3), contents(4), font(5).
  """
  def glyph_page do
    PdfBuilder.new()
    |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
    |> PdfBuilder.add_object("<< /Type /Pages /Count 1 /Kids [3 0 R] >>")
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] " <>
        "/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>"
    )
    |> PdfBuilder.add_stream_object("BT /F1 12 Tf 10 20 Td (A) Tj 1 0 0 1 40 20 Tm (B) Tj ET")
    |> PdfBuilder.add_object("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
    |> PdfBuilder.build()
  end

  @doc "Two glyph pages (same content layout) for UID-stability-under-edit tests."
  def two_glyph_pages do
    PdfBuilder.new()
    |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
    |> PdfBuilder.add_object("<< /Type /Pages /Count 2 /Kids [3 0 R 4 0 R] >>")
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] " <>
        "/Resources << /Font << /F1 7 0 R >> >> /Contents 5 0 R >>"
    )
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] " <>
        "/Resources << /Font << /F1 7 0 R >> >> /Contents 6 0 R >>"
    )
    |> PdfBuilder.add_stream_object("BT /F1 12 Tf 10 700 Td (One) Tj ET")
    |> PdfBuilder.add_stream_object("BT /F1 12 Tf 10 700 Td (Two) Tj ET")
    |> PdfBuilder.add_object("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
    |> PdfBuilder.build()
  end
```

- [ ] **Step 2: Write the failing test**

```elixir
# test/pdf_ex/content/glyph_emission_test.exs
defmodule PdfEx.Content.GlyphEmissionTest do
  use ExUnit.Case, async: true
  alias PdfEx.Support.PdfFixtures
  alias PdfEx.Content.Interpreter
  alias PdfEx.Model.Glyph

  test "interpret_with_glyphs emits one glyph per char with span coordinates" do
    {:ok, doc} = PdfEx.open(PdfFixtures.glyph_page())
    {:ok, [page]} = PdfEx.pages(doc)

    content = "BT /F1 12 Tf 10 20 Td (A) Tj 1 0 0 1 40 20 Tm (B) Tj ET"
    %{glyphs: glyphs} = Interpreter.interpret_with_glyphs(content, doc, page.resources)

    assert [%Glyph{} = a, %Glyph{} = b] = glyphs
    assert {a.char, a.x, a.y} == {"A", 10.0, 20.0}
    assert {b.char, b.x, b.y} == {"B", 40.0, 20.0}
    assert a.char_code == ?A
    assert a.font_ref == "F1"
    assert a.font_size == 12.0
    # ids are assigned later (by PdfEx.Glyphs); the interpreter records ordinals
    assert a.id == nil
    assert {a.show_op_index, a.glyph_index} == {0, 0}
    assert {b.show_op_index, b.glyph_index} == {1, 0}
  end

  test "glyphs within one show op advance by the width approximation" do
    {:ok, doc} = PdfEx.open(PdfFixtures.glyph_page())
    {:ok, [page]} = PdfEx.pages(doc)

    content = "BT /F1 10 Tf 0 0 Td (AB) Tj ET"
    %{glyphs: [a, b]} = Interpreter.interpret_with_glyphs(content, doc, page.resources)

    assert a.x == 0.0
    assert_in_delta b.x, 10 * 0.6, 0.001
    assert {b.show_op_index, b.glyph_index} == {0, 1}
  end

  test "interpret/3 is unchanged (fragments only)" do
    {:ok, doc} = PdfEx.open(PdfFixtures.glyph_page())
    {:ok, [page]} = PdfEx.pages(doc)

    frags = Interpreter.interpret("BT /F1 12 Tf 10 20 Td (A) Tj ET", doc, page.resources)
    assert [%Interpreter.TextFragment{text: "A"}] = frags
  end
end
```

- [ ] **Step 3: Run test to verify it fails**

Run: `mix test test/pdf_ex/content/glyph_emission_test.exs`
Expected: FAIL — `PdfEx.Model.Glyph` and `interpret_with_glyphs/3` undefined.

- [ ] **Step 4: Write minimal implementation**

```elixir
# lib/pdf_ex/model/glyph.ex
defmodule PdfEx.Model.Glyph do
  @moduledoc """
  A positioned glyph in the page IDM (fix G).

  `id` is the opaque stable UID ("p_<page_obj_id>_g_<seq>"), assigned by
  `PdfEx.Glyphs.index/1` — `nil` straight out of the interpreter.
  `show_op_index`/`glyph_index` locate the glyph inside its content stream
  (0-based show-operator ordinal, character ordinal within that operator).
  `font_ref` is the page-resource font key as a binary (never an atom —
  untrusted input).
  """

  @type t :: %__MODULE__{
          id: binary() | nil,
          char: String.t(),
          char_code: non_neg_integer(),
          font_ref: binary() | nil,
          font_size: float(),
          x: float(),
          y: float(),
          show_op_index: non_neg_integer(),
          glyph_index: non_neg_integer()
        }

  defstruct [:id, :char, :char_code, :font_ref, :font_size, :x, :y, :show_op_index, :glyph_index]
end
```

In `lib/pdf_ex/content/interpreter.ex`:

1. Add to the `defstruct` (after `fragments: []`):

```elixir
            glyphs: [],
            show_op_index: 0
```

2. Add the new public entry point directly under `interpret/3` (and add `alias PdfEx.Model.Glyph` to the alias block):

```elixir
  @doc """
  Like `interpret/3` but also returns per-glyph records with show-op ordinals.
  Glyph `id` is nil here — UIDs are assigned by `PdfEx.Glyphs.index/1`.
  """
  @spec interpret_with_glyphs(binary(), PdfEx.Document.t(), map()) :: %{
          fragments: [TextFragment.t()],
          glyphs: [Glyph.t()]
        }
  def interpret_with_glyphs(content_bytes, doc, resources) when is_binary(content_bytes) do
    state = %__MODULE__{}
    state = preload_fonts(state, resources, doc)

    case run_loop(content_bytes, 0, state) do
      {:ok, final} ->
        %{fragments: Enum.reverse(final.fragments), glyphs: Enum.reverse(final.glyphs)}

      {:error, _} ->
        %{fragments: [], glyphs: []}
    end
  end
```

3. In `emit_fragment/2`, after `frag = %TextFragment{...}` and before `new_tm = ...`, emit per-char glyphs and bump the ordinal. Replace the whole function with:

```elixir
  defp emit_fragment(state, bytes) do
    text = decode_string(bytes, state.t_f, state)
    {_a, _b, _c, _d, x, y} = state.tm
    font_size = state.font_size
    char_count = String.length(text)
    char_width = font_size * 0.6
    width = char_count * char_width

    frag = %TextFragment{text: text, x: x, y: y, width: width, font_size: font_size}

    glyphs =
      text
      |> String.graphemes()
      |> Enum.with_index()
      |> Enum.map(fn {ch, i} ->
        %Glyph{
          char: ch,
          char_code: ch |> String.to_charlist() |> hd(),
          font_ref: state.t_f,
          font_size: font_size,
          x: x + i * char_width,
          y: y,
          show_op_index: state.show_op_index,
          glyph_index: i
        }
      end)

    new_tm = advance_text_matrix(state.tm, width)

    %{
      state
      | tm: new_tm,
        fragments: [frag | state.fragments],
        glyphs: Enum.reverse(glyphs) ++ state.glyphs,
        show_op_index: state.show_op_index + 1,
        operand_stack: []
    }
  end
```

**Show-op ordinal caveat:** a `TJ` array calls `emit_fragment` once per string element, which would bump the ordinal per element. Fix `render_tj/2` so the whole `TJ` is ONE show op: snapshot the ordinal before the reduce, force every element to use it, and bump once at the end. Replace `render_tj/2` with:

```elixir
  defp render_tj(state, array) do
    op_index = state.show_op_index

    final_state =
      Enum.reduce(array, state, fn
        {:literal_string, bytes}, s ->
          # Pin the ordinal: every string in this TJ belongs to the same show op.
          s2 = emit_fragment(%{s | show_op_index: op_index}, bytes)
          %{s2 | show_op_index: op_index}

        {:hex_string, bytes}, s ->
          s2 = emit_fragment(%{s | show_op_index: op_index}, bytes)
          %{s2 | show_op_index: op_index}

        {:number, kern}, s ->
          {a, b, c, d, e, f} = s.tm
          adjust = -kern / 1000.0 * s.font_size
          %{s | tm: {a, b, c, d, e + adjust, f}}

        _, s ->
          s
      end)

    %{final_state | show_op_index: op_index + 1, operand_stack: []}
  end
```

**`glyph_index` caveat for TJ:** with multiple strings in one `TJ`, `emit_fragment` restarts `glyph_index` at 0 per string. Make the index continue across the op: change the `Enum.with_index()` call in `emit_fragment` to `Enum.with_index(glyph_index_offset(state))` and add:

```elixir
  # Continue glyph numbering across multiple strings of one TJ op.
  defp glyph_index_offset(state) do
    case state.glyphs do
      [%Glyph{show_op_index: prev_op, glyph_index: prev_idx} | _] ->
        if prev_op == state.show_op_index, do: prev_idx + 1, else: 0

      _ ->
        0
    end
  end
```

- [ ] **Step 5: Run test to verify it passes**

Run: `mix test test/pdf_ex/content/glyph_emission_test.exs && mix test`
Expected: PASS; full suite green (`interpret/3` callers unaffected — glyphs ride along unused).

- [ ] **Step 6: Commit**

```bash
git add lib/pdf_ex/model/glyph.ex lib/pdf_ex/content/interpreter.ex test/support/pdf_fixtures.ex test/pdf_ex/content/glyph_emission_test.exs
git commit -m "feat(idm): Model.Glyph + per-glyph emission with show-op ordinals"
```

---

### Task 2: Content.Tokens.parse_ops/1 — operators with byte regions

**Files:**
- Create: `lib/pdf_ex/content/tokens.ex`
- Test: `test/pdf_ex/content/tokens_test.exs`

Each op's `region` is `{start, stop}`: `start` = byte offset where scanning for the op's first operand began (end of the previous op, 0 for the first), `stop` = offset just past the operator keyword. Splicing `[start, stop)` with freshly rendered `operands + operator` is the token-span patch primitive.

- [ ] **Step 1: Write the failing test**

```elixir
# test/pdf_ex/content/tokens_test.exs
defmodule PdfEx.Content.TokensTest do
  use ExUnit.Case, async: true
  alias PdfEx.Content.Tokens

  test "ops carry operands, operator, and contiguous byte regions" do
    content = "BT /F1 12 Tf 10 20 Td (A) Tj ET"
    ops = Tokens.parse_ops(content)

    assert Enum.map(ops, & &1.operator) == [:BT, :Tf, :Td, :Tj, :ET]

    td = Enum.at(ops, 2)
    assert td.operands == [{:number, 10}, {:number, 20}]
    {start, stop} = td.region
    assert binary_part(content, start, stop - start) == " 10 20 Td"

    # Regions tile the binary: each op starts where the previous stopped.
    Enum.reduce(ops, 0, fn op, prev_stop ->
      {start, stop} = op.region
      assert start == prev_stop
      stop
    end)
  end

  test "TJ arrays are a single operand" do
    ops = Tokens.parse_ops("BT [ (A) -120 (B) ] TJ ET")
    tj = Enum.at(ops, 1)
    assert tj.operator == :TJ
    assert [[{:literal_string, "A"}, {:number, -120}, {:literal_string, "B"}]] = tj.operands
  end

  test "junk bytes between ops do not crash; trailing operands without operator are dropped" do
    assert Tokens.parse_ops("10 20") == []
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `mix test test/pdf_ex/content/tokens_test.exs`
Expected: FAIL — module not available.

- [ ] **Step 3: Write minimal implementation**

```elixir
# lib/pdf_ex/content/tokens.ex
defmodule PdfEx.Content.Tokens do
  @moduledoc """
  Token-level operator list for content streams, with byte regions.

  An op's region is {start, stop}: start = end of the previous op (0 for the
  first), stop = just past the operator keyword. Regions tile the stream, so
  splicing one region rewrites exactly one operator and its operands —
  the patch primitive for the lazy dual-AST (no regeneration).
  """

  alias PdfEx.COS.Lexer

  @type op :: %{operator: atom() | binary(), operands: [term()], region: {non_neg_integer(), non_neg_integer()}}

  @spec parse_ops(binary()) :: [op()]
  def parse_ops(bin) when is_binary(bin) do
    walk(bin, 0, 0, [], [])
  end

  defp walk(bin, offset, _region_start, _operands, acc) when offset >= byte_size(bin),
    do: Enum.reverse(acc)

  defp walk(bin, offset, region_start, operands, acc) do
    case Lexer.tokenize_next(bin, offset) do
      :eof ->
        Enum.reverse(acc)

      {:ok, :array_open, next} ->
        {array, after_array} = collect_array(bin, next, [])
        walk(bin, after_array, region_start, [array | operands], acc)

      {:ok, {:keyword, op}, next} ->
        entry = %{operator: op, operands: Enum.reverse(operands), region: {region_start, next}}
        walk(bin, next, next, [], [entry | acc])

      {:ok, token, next} ->
        walk(bin, next, region_start, [token | operands], acc)

      {:error, _} ->
        walk(bin, offset + 1, region_start, operands, acc)
    end
  end

  defp collect_array(bin, offset, acc) do
    case Lexer.tokenize_next(bin, offset) do
      {:ok, :array_close, next} -> {Enum.reverse(acc), next}
      {:ok, :array_open, next} ->
        {nested, after_nested} = collect_array(bin, next, [])
        collect_array(bin, after_nested, [nested | acc])

      {:ok, token, next} -> collect_array(bin, next, [token | acc])
      :eof -> {Enum.reverse(acc), offset}
      {:error, _} -> {Enum.reverse(acc), offset + 1}
    end
  end
end
```

- [ ] **Step 4: Run test to verify it passes**

Run: `mix test test/pdf_ex/content/tokens_test.exs`
Expected: PASS. (Note the region-tiling property test — it pins the splice invariant.)

- [ ] **Step 5: Commit**

```bash
git add lib/pdf_ex/content/tokens.ex test/pdf_ex/content/tokens_test.exs
git commit -m "feat(idm): token-level content op list with byte regions"
```

---

### Task 3: Document fields + PdfEx.Glyphs.index/1

**Files:**
- Modify: `lib/pdf_ex/document.ex`
- Create: `lib/pdf_ex/glyphs.ex`
- Test: `test/pdf_ex/glyphs_test.exs`

- [ ] **Step 1: Write the failing test**

```elixir
# test/pdf_ex/glyphs_test.exs
defmodule PdfEx.GlyphsTest do
  use ExUnit.Case, async: true
  alias PdfEx.Support.PdfFixtures
  alias PdfEx.{Glyphs, Editor, Serializer}

  test "index/1 assigns page-object-id UIDs and a uid_index" do
    {:ok, doc} = PdfEx.open(PdfFixtures.glyph_page())
    {:ok, doc} = Glyphs.index(doc)

    # Page object is id 3; two glyphs on it.
    assert [%{id: "p_3_g_0", char: "A"}, %{id: "p_3_g_1", char: "B"}] = doc.glyphs[{3, 0}]

    assert doc.uid_index["p_3_g_0"] == {:glyph, {4, 0}, 0, 0}
    assert doc.uid_index["p_3_g_1"] == {:glyph, {4, 0}, 1, 0}
  end

  test "UID stability: two parses produce identical uid_index keys" do
    bytes = PdfFixtures.glyph_page()
    {:ok, d1} = PdfEx.open(bytes)
    {:ok, d1} = Glyphs.index(d1)
    {:ok, d2} = PdfEx.open(bytes)
    {:ok, d2} = Glyphs.index(d2)

    assert Map.keys(d1.uid_index) |> Enum.sort() == Map.keys(d2.uid_index) |> Enum.sort()
  end

  test "UID stability: deleting page 1 (Phase 2) does not renumber page 2 UIDs" do
    {:ok, doc} = PdfEx.open(PdfFixtures.two_glyph_pages())
    {:ok, doc} = Glyphs.index(doc)
    before_uids = doc.glyphs[{4, 0}] |> Enum.map(& &1.id)

    {:ok, edited} = Editor.delete_page(doc, 1)
    {:ok, reopened} = PdfEx.open(Serializer.serialize(edited, []))
    {:ok, reopened} = Glyphs.index(reopened)

    assert reopened.glyphs[{4, 0}] |> Enum.map(& &1.id) == before_uids
  end

  test "index/1 is idempotent (memoized)" do
    {:ok, doc} = PdfEx.open(PdfFixtures.glyph_page())
    {:ok, once} = Glyphs.index(doc)
    {:ok, twice} = Glyphs.index(once)
    assert once.uid_index == twice.uid_index
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `mix test test/pdf_ex/glyphs_test.exs`
Expected: FAIL — `PdfEx.Glyphs` not available.

- [ ] **Step 3: Write minimal implementation**

In `lib/pdf_ex/document.ex`, extend the type and defstruct with two lazy fields:

```elixir
          glyphs: %{ref_key() => [PdfEx.Model.Glyph.t()]} | nil,
          uid_index: %{binary() => {:glyph, ref_key(), non_neg_integer(), non_neg_integer()}} | nil
```

```elixir
            glyphs: nil,
            uid_index: nil
```

(`glyphs` is keyed by the **page object** ref_key; `uid_index` values point at the **contents object** ref_key.)

```elixir
# lib/pdf_ex/glyphs.ex
defmodule PdfEx.Glyphs do
  @moduledoc """
  Lazy glyph projection: builds `doc.glyphs` (per page-object ref) and
  `doc.uid_index` ("p_<page_obj_id>_g_<seq>" -> {:glyph, contents_ref,
  show_op_index, glyph_index}).

  UIDs key on the page OBJECT id, so structural edits (Phase 2) never
  renumber surviving pages' glyphs. Only the first /Contents stream of a
  page is indexed in Phase 3 (documented limitation).
  """

  alias PdfEx.{Document, Error, PageTree, Resolver}
  alias PdfEx.Content.Interpreter
  alias PdfEx.COS.{Reference, Stream}
  alias PdfEx.Filter.FlateDecode

  @spec index(Document.t()) :: {:ok, Document.t()} | {:error, Error.t()}
  def index(%Document{glyphs: g, uid_index: u} = doc) when g != nil and u != nil, do: {:ok, doc}

  def index(%Document{} = doc) do
    case PdfEx.pages(doc) do
      {:ok, pages} ->
        {glyphs, uid_index} =
          Enum.reduce(pages, {%{}, %{}}, fn page, {gacc, uacc} ->
            index_page(doc, page, gacc, uacc)
          end)

        {:ok, %{doc | glyphs: glyphs, uid_index: uid_index}}

      {:error, reason} ->
        {:error, Error.new(:cannot_index_glyphs, inspect(reason))}
    end
  end

  defp index_page(doc, page, gacc, uacc) do
    {page_id, _gen} = page.id

    case first_contents_ref(page) do
      nil ->
        {gacc, uacc}

      contents_ref ->
        case content_bytes(doc, contents_ref) do
          {:ok, bytes} ->
            %{glyphs: raw} = Interpreter.interpret_with_glyphs(bytes, doc, page.resources)

            glyphs =
              raw
              |> Enum.with_index()
              |> Enum.map(fn {g, seq} -> %{g | id: "p_#{page_id}_g_#{seq}"} end)

            uids =
              Map.new(glyphs, fn g ->
                {g.id, {:glyph, contents_ref, g.show_op_index, g.glyph_index}}
              end)

            {Map.put(gacc, page.id, glyphs), Map.merge(uacc, uids)}

          _ ->
            {gacc, uacc}
        end
    end
  end

  defp first_contents_ref(page) do
    case page.contents do
      [%Reference{id: id, gen: gen} | _] -> {id, gen}
      _ -> nil
    end
  end

  @doc "Raw (decompressed) bytes of a content stream object."
  @spec content_bytes(Document.t(), Document.ref_key()) :: {:ok, binary()} | {:error, any()}
  def content_bytes(doc, ref) do
    case Resolver.resolve(doc, ref) do
      {:ok, %Stream{dictionary: dict, raw_bytes: bytes}} ->
        case dict[:Filter] || dict[:F] do
          :FlateDecode ->
            case FlateDecode.decode(bytes, dict[:DecodeParms] || dict[:DP]) do
              {:ok, data} -> {:ok, data}
              _ -> {:ok, bytes}
            end

          nil ->
            {:ok, bytes}

          _ ->
            {:ok, bytes}
        end

      {:ok, _} ->
        {:error, :not_a_stream}

      {:error, reason} ->
        {:error, reason}
    end
  end
end
```

Note: `Error.new/2` is the existing two-arg constructor (`reason`, `message`).

- [ ] **Step 4: Run test to verify it passes**

Run: `mix test test/pdf_ex/glyphs_test.exs && mix test`
Expected: PASS; full suite green.

- [ ] **Step 5: Commit**

```bash
git add lib/pdf_ex/document.ex lib/pdf_ex/glyphs.ex test/pdf_ex/glyphs_test.exs
git commit -m "feat(idm): lazy glyph index with page-object-keyed stable UIDs"
```

---

### Task 4: Convert.to_html/2 (visual mode)

**Files:**
- Create: `lib/pdf_ex/convert.ex`
- Test: `test/pdf_ex/convert_html_test.exs`

- [ ] **Step 1: Write the failing test**

```elixir
# test/pdf_ex/convert_html_test.exs
defmodule PdfEx.ConvertHtmlTest do
  use ExUnit.Case, async: true
  alias PdfEx.Support.PdfFixtures
  alias PdfEx.Convert

  test "visual mode: one data-uid span per glyph with transformed coordinates" do
    {:ok, doc} = PdfEx.open(PdfFixtures.glyph_page())
    {:ok, html} = Convert.to_html(doc, mode: :visual)

    # y_html = 792 - 20 - 12 = 760
    assert html =~ ~s(data-uid="p_3_g_0")
    assert html =~ ~s(data-uid="p_3_g_1")
    assert html =~ ~r/data-uid="p_3_g_0"[^>]*left:10(\.0)?px/
    assert html =~ ~r/data-uid="p_3_g_0"[^>]*top:760(\.0)?px/
    assert html =~ ~r/data-uid="p_3_g_1"[^>]*left:40(\.0)?px/
    assert html =~ ">A</span>"
    assert html =~ ">B</span>"
  end

  test "glyph text is HTML-escaped" do
    bytes =
      PdfEx.Support.PdfBuilder.new()
      |> PdfEx.Support.PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
      |> PdfEx.Support.PdfBuilder.add_object("<< /Type /Pages /Count 1 /Kids [3 0 R] >>")
      |> PdfEx.Support.PdfBuilder.add_object(
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] " <>
          "/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>"
      )
      |> PdfEx.Support.PdfBuilder.add_stream_object("BT /F1 12 Tf 10 20 Td (<&>) Tj ET")
      |> PdfEx.Support.PdfBuilder.add_object(
        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"
      )
      |> PdfEx.Support.PdfBuilder.build()

    {:ok, doc} = PdfEx.open(bytes)
    {:ok, html} = Convert.to_html(doc, mode: :visual)

    assert html =~ ">&lt;</span>"
    assert html =~ ">&amp;</span>"
    assert html =~ ">&gt;</span>"
  end

  test "unsupported mode errors" do
    {:ok, doc} = PdfEx.open(PdfFixtures.glyph_page())
    assert {:error, %PdfEx.Error{reason: :unsupported_mode}} = Convert.to_html(doc, mode: :semantic)
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `mix test test/pdf_ex/convert_html_test.exs`
Expected: FAIL — `PdfEx.Convert` not available.

- [ ] **Step 3: Write minimal implementation**

```elixir
# lib/pdf_ex/convert.ex
defmodule PdfEx.Convert do
  @moduledoc """
  Projections of the document IDM. Phase 3: visual HTML — one absolutely
  positioned `<span data-uid=...>` per glyph; `y_html = mediabox_height -
  y_pdf - font_size`. Semantic mode is Tier 2.
  """

  alias PdfEx.{Document, Error, Glyphs}

  @spec to_html(Document.t(), keyword()) :: {:ok, binary()} | {:error, Error.t()}
  def to_html(%Document{} = doc, opts \\ []) do
    case Keyword.get(opts, :mode, :visual) do
      :visual -> visual_html(doc)
      _ -> {:error, Error.new(:unsupported_mode)}
    end
  end

  defp visual_html(doc) do
    with {:ok, indexed} <- Glyphs.index(doc),
         {:ok, pages} <- PdfEx.pages(indexed) do
      body =
        Enum.map_join(pages, "\n", fn page ->
          height = mediabox_height(page.mediabox)
          glyphs = indexed.glyphs[page.id] || []

          spans =
            Enum.map_join(glyphs, "\n", fn g ->
              top = height - g.y - g.font_size

              ~s(<span data-uid="#{g.id}" style="position:absolute;) <>
                ~s(left:#{fmt(g.x)}px;top:#{fmt(top)}px;font-size:#{fmt(g.font_size)}px">) <>
                escape(g.char) <> "</span>"
            end)

          ~s(<div class="pdf-page" style="position:relative;width:#{fmt(mediabox_width(page.mediabox))}px;) <>
            ~s(height:#{fmt(height)}px">\n) <> spans <> "\n</div>"
        end)

      {:ok, "<!DOCTYPE html>\n<html><body>\n" <> body <> "\n</body></html>"}
    else
      {:error, %Error{} = e} -> {:error, e}
      {:error, reason} -> {:error, Error.new(:cannot_render_html, inspect(reason))}
    end
  end

  defp mediabox_height([_x0, y0, _x1, y1]), do: y1 - y0
  defp mediabox_height(_), do: 792

  defp mediabox_width([x0, _y0, x1, _y1]), do: x1 - x0
  defp mediabox_width(_), do: 612

  defp fmt(n) when is_integer(n), do: Integer.to_string(n)

  defp fmt(n) when is_float(n) do
    if n == Float.round(n), do: Integer.to_string(trunc(n)), else: Float.to_string(n)
  end

  defp escape(text) do
    text
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
  end
end
```

- [ ] **Step 4: Run test to verify it passes**

Run: `mix test test/pdf_ex/convert_html_test.exs && mix test`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/pdf_ex/convert.ex test/pdf_ex/convert_html_test.exs
git commit -m "feat(idm): visual HTML projection with data-uid spans"
```

---

### Task 5: Convert.apply_visual_mutation/3 — the round-trip gate

**Files:**
- Modify: `lib/pdf_ex/convert.ex`
- Test: `test/pdf_ex/convert_mutation_test.exs`

- [ ] **Step 1: Write the failing test**

```elixir
# test/pdf_ex/convert_mutation_test.exs
defmodule PdfEx.ConvertMutationTest do
  use ExUnit.Case, async: true
  alias PdfEx.Support.PdfFixtures
  alias PdfEx.{Convert, Glyphs, Serializer}

  defp indexed_doc do
    {:ok, doc} = PdfEx.open(PdfFixtures.glyph_page())
    {:ok, doc} = Glyphs.index(doc)
    doc
  end

  test "round-trip: move A by +5x; B and all other bytes untouched" do
    doc = indexed_doc()
    bytes = doc.source

    {:ok, doc2} = Convert.apply_visual_mutation(doc, "p_3_g_0", %{x: 15, y: 20})

    # Only the /Contents object is dirty.
    assert Map.keys(doc2.dirty_objects) == [{4, 0}]

    out = Serializer.serialize(doc2, [])
    assert binary_part(out, 0, byte_size(bytes)) == bytes

    {:ok, reopened} = PdfEx.open(out)
    {:ok, reopened} = Glyphs.index(reopened)

    [a, b] = reopened.glyphs[{3, 0}]
    assert {a.id, a.x, a.y} == {"p_3_g_0", 15.0, 20.0}
    # B's absolute Tm span is untouched.
    assert {b.id, b.x, b.y} == {"p_3_g_1", 40.0, 20.0}
  end

  test "no-op mutation leaves dirty_objects empty; serialize short-circuits to source" do
    doc = indexed_doc()
    {:ok, doc2} = Convert.apply_visual_mutation(doc, "p_3_g_0", %{x: 10, y: 20})

    assert doc2.dirty_objects == %{}
    assert Serializer.serialize(doc2, []) == doc.source
  end

  test "mutating the Tm-positioned glyph patches the Tm translation" do
    doc = indexed_doc()
    {:ok, doc2} = Convert.apply_visual_mutation(doc, "p_3_g_1", %{x: 42, y: 25})
    {:ok, reopened} = PdfEx.open(Serializer.serialize(doc2, []))
    {:ok, reopened} = Glyphs.index(reopened)

    [a, b] = reopened.glyphs[{3, 0}]
    assert {a.x, a.y} == {10.0, 20.0}
    assert {b.x, b.y} == {42.0, 25.0}
  end

  test "unknown uid errors" do
    doc = indexed_doc()

    assert {:error, %PdfEx.Error{reason: :unknown_uid}} =
             Convert.apply_visual_mutation(doc, "p_9_g_9", %{x: 1, y: 1})
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `mix test test/pdf_ex/convert_mutation_test.exs`
Expected: FAIL — `apply_visual_mutation/3` undefined.

- [ ] **Step 3: Write minimal implementation**

Add to `lib/pdf_ex/convert.ex` (new aliases: `alias PdfEx.Content.Tokens`, `alias PdfEx.COS.Stream`, `alias PdfEx.Resolver`):

```elixir
  @positioning_ops [:Td, :TD, :Tm]
  @show_ops [:Tj, :TJ, :"'", :"\""]

  @doc """
  Moves the span containing `uid` so that glyph lands at the given x/y.

  Token-span patch: rewrites only the nearest preceding Td/TD/Tm operands in
  the content stream (no regeneration); marks only that /Contents object
  dirty. Equal-position mutations are no-ops (dirty_objects untouched).
  """
  @spec apply_visual_mutation(Document.t(), binary(), %{x: number(), y: number()}) ::
          {:ok, Document.t()} | {:error, Error.t()}
  def apply_visual_mutation(%Document{} = doc, uid, %{x: new_x, y: new_y}) do
    with {:ok, indexed} <- Glyphs.index(doc),
         {:ok, contents_ref, op_index, glyph} <- lookup(indexed, uid) do
      dx = new_x / 1.0 - glyph.x
      dy = new_y / 1.0 - glyph.y

      if dx == 0.0 and dy == 0.0 do
        {:ok, indexed}
      else
        patch_position(indexed, contents_ref, op_index, dx, dy)
      end
    end
  end

  defp lookup(doc, uid) do
    case doc.uid_index[uid] do
      {:glyph, contents_ref, op_index, _glyph_idx} ->
        glyph = doc.glyphs |> Map.values() |> List.flatten() |> Enum.find(&(&1.id == uid))
        {:ok, contents_ref, op_index, glyph}

      _ ->
        {:error, Error.new(:unknown_uid)}
    end
  end

  defp patch_position(doc, contents_ref, op_index, dx, dy) do
    with {:ok, %Stream{dictionary: dict} = stream} <- resolve_stream(doc, contents_ref),
         :ok <- ensure_uncompressed(dict),
         bytes = stream.raw_bytes,
         {:ok, pos_op} <- find_positioning_op(Tokens.parse_ops(bytes), op_index) do
      {start, stop} = pos_op.region
      replacement = " " <> render_patched(pos_op, dx, dy)

      new_bytes =
        binary_part(bytes, 0, start) <>
          replacement <> binary_part(bytes, stop, byte_size(bytes) - stop)

      new_stream = %Stream{
        dictionary: Map.put(dict, :Length, byte_size(new_bytes)),
        raw_bytes: new_bytes
      }

      dirty = Map.put(doc.dirty_objects, contents_ref, {:update, new_stream})
      # Positions changed: drop the memoized projection so it rebuilds lazily.
      {:ok, %{doc | dirty_objects: dirty, glyphs: nil, uid_index: nil}}
    end
  end

  defp resolve_stream(doc, ref) do
    case Resolver.resolve(doc, ref) do
      {:ok, %Stream{} = s} -> {:ok, s}
      _ -> {:error, Error.new(:contents_not_a_stream)}
    end
  end

  defp ensure_uncompressed(dict) do
    if dict[:Filter] || dict[:F],
      do: {:error, Error.new(:unsupported_filter, "Phase 3 patches uncompressed streams only")},
      else: :ok
  end

  # The Nth show op's position comes from the nearest preceding Td/TD/Tm.
  defp find_positioning_op(ops, show_op_index) do
    show_positions =
      ops
      |> Enum.with_index()
      |> Enum.filter(fn {op, _i} -> op.operator in @show_ops end)

    case Enum.at(show_positions, show_op_index) do
      nil ->
        {:error, Error.new(:unknown_uid)}

      {_show_op, ops_idx} ->
        ops
        |> Enum.take(ops_idx)
        |> Enum.reverse()
        |> Enum.find(&(&1.operator in @positioning_ops))
        |> case do
          nil -> {:error, Error.new(:unpatchable, "no Td/TD/Tm precedes this span")}
          pos_op -> {:ok, pos_op}
        end
    end
  end

  defp render_patched(%{operator: op, operands: operands}, dx, dy) when op in [:Td, :TD] do
    [{:number, tx}, {:number, ty}] = operands
    "#{fmt_num(tx + dx)} #{fmt_num(ty + dy)} #{op}"
  end

  defp render_patched(%{operator: :Tm, operands: operands}, dx, dy) do
    [{:number, a}, {:number, b}, {:number, c}, {:number, d}, {:number, e}, {:number, f}] =
      operands

    # Delta applies to the translation components only (documented limitation
    # for scaled/rotated matrices).
    Enum.map_join([a, b, c, d, e + dx, f + dy], " ", &fmt_num/1) <> " Tm"
  end

  defp fmt_num(n) do
    rounded = Float.round(n / 1.0, 6)
    if rounded == Float.round(rounded), do: Integer.to_string(trunc(rounded)), else: PdfEx.COS.Serializer.serialize_val(rounded)
  end
```

- [ ] **Step 4: Run test to verify it passes**

Run: `mix test test/pdf_ex/convert_mutation_test.exs && mix test`
Expected: PASS; full suite green.

- [ ] **Step 5: Commit**

```bash
git add lib/pdf_ex/convert.ex test/pdf_ex/convert_mutation_test.exs
git commit -m "feat(idm): visual position mutation via token-span patch (round-trip gate)"
```

---

### Task 6: Final gates

- [ ] **Step 1: Run the full quality gate**

Run: `mix format --check-formatted && mix compile --warnings-as-errors && mix test`
Expected: all green. If format fails, run `mix format` and re-check.

- [ ] **Step 2: Dialyzer**

Run: `mix dialyzer`
Expected: no NEW warnings (3 pre-existing defensive-dead-code warnings accepted).

- [ ] **Step 3: Commit any fixes**

```bash
git add -A && git commit -m "chore(idm): phase-3 gates green" --allow-empty
```

---

## Self-review notes (author)

- **Spec coverage:** UID allocation + `uid_index` (Tasks 1, 3), `%Model.Glyph{}` with binary `font_ref` (Task 1), `to_html mode: :visual` with the `y_html` transform + escaping via dedicated escape (Task 4), `apply_visual_mutation` patch-in-place through `dirty_objects`/`serialize` (Task 5), UID stability across re-parse AND across a Phase 2 structural edit (Task 3 tests), round-trip + only-one-object-dirty + no-op-short-circuit gates (Task 5 tests), quality gates (Task 6).
- **Type consistency:** `uid_index` values are `{:glyph, contents_ref_key, show_op_index, glyph_index}` in Tasks 3 and 5; `doc.glyphs` keyed by page ref_key in Tasks 3, 4, 5; `Tokens.parse_ops/1` regions `{start, stop}` consumed by Task 5's splice; `interpret_with_glyphs/3` return map used in Task 3.
- **Escaping note:** the spec says reuse `PdfEx.COS.PdfString` — that module escapes *PDF literal strings*, which is wrong for HTML; HTML needs `& < >` entity escaping, implemented in `Convert.escape/1`. PdfString remains the single home for PDF-side escaping (nothing in this phase writes PDF strings).
- **Out of scope (correct):** semantic HTML, text replacement, reflow, CID, compressed-stream patching, multi-`/Contents` pages, session server — all Tier 2.
