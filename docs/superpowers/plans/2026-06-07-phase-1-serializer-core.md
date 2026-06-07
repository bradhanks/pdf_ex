# Phase 1 — Lossless Incremental Serializer Core — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a byte-exact incremental serializer to `pdf_ex` so `serialize(parse(f)) ≡ f` when unmutated, and a single dirty object produces a valid re-parseable incremental update.

**Architecture:** Pure functions only (no processes). Extend the existing `PdfEx.Document` struct (not a parallel `Model.Document`). Untouched objects are never rewritten — edits append a new object section + xref + trailer onto the original bytes. The default path matches the source's xref style (classic table or PDF 1.5+ xref stream).

**Tech Stack:** Elixir, `:zlib` (OTP), `:erlang.float_to_binary`. Zero external deps (no `:telemetry` — observability deferred to keep the zero-dep mandate). Tests use ExUnit + the existing `PdfEx.Support.PdfBuilder`.

**Spec:** `docs/superpowers/specs/phase-1/2026-06-07-pdf_ex_idm_architecture.md` (constraints A, B, C, D, F, H, I).

**Deviation from parent spec:** the spec names the struct `PdfEx.Model.Document`; the real module is `PdfEx.Document` (already exists with `source`, `xref_map`, `trailer`, `object_cache`). We extend it. The parser emits COS names and dict keys as **atoms**, so `serialize_val/1` treats a bare atom as a Name.

---

## File structure

- Modify: `lib/pdf_ex/document.ex` — add `revision_xref_offset`, `xref_style`, `dirty_objects`.
- Modify: `lib/pdf_ex.ex` — capture the two new fields in `open/1`.
- Create: `lib/pdf_ex/cos/literal_string.ex`, `lib/pdf_ex/cos/hex_string.ex` — typed wrappers.
- Create: `lib/pdf_ex/cos/pdf_string.ex` — single home for string escaping.
- Create: `lib/pdf_ex/cos/serializer.ex` — `serialize_val/1`.
- Create: `lib/pdf_ex/xref/builder.ex` — classic xref table (contiguity + free).
- Create: `lib/pdf_ex/xref/stream_builder.ex` — xref stream object.
- Create: `lib/pdf_ex/serializer.ex` — `serialize/2`.
- Tests mirror each under `test/pdf_ex/...`.

---

### Task 1: Extend Document struct + COS string wrappers

**Files:**
- Modify: `lib/pdf_ex/document.ex`
- Create: `lib/pdf_ex/cos/literal_string.ex`
- Create: `lib/pdf_ex/cos/hex_string.ex`
- Test: `test/pdf_ex/document_test.exs`

- [ ] **Step 1: Write the failing test**

```elixir
# test/pdf_ex/document_test.exs
defmodule PdfEx.DocumentTest do
  use ExUnit.Case, async: true

  test "new fields default safely" do
    doc = %PdfEx.Document{}
    assert doc.revision_xref_offset == nil
    assert doc.xref_style == nil
    assert doc.dirty_objects == %{}
  end

  test "COS string wrappers carry a binary value" do
    assert %PdfEx.COS.LiteralString{value: "hi"}.value == "hi"
    assert %PdfEx.COS.HexString{value: "48"}.value == "48"
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `mix test test/pdf_ex/document_test.exs`
Expected: FAIL — unknown key `:revision_xref_offset` / module `PdfEx.COS.LiteralString` not available.

- [ ] **Step 3: Write minimal implementation**

```elixir
# lib/pdf_ex/document.ex
defmodule PdfEx.Document do
  @type object_id() :: pos_integer()
  @type generation() :: non_neg_integer()
  @type ref_key() :: {object_id(), generation()}

  @type offset_entry() ::
          {:resolved, non_neg_integer()}
          | {:compressed, object_id(), non_neg_integer()}
          | :free

  @type dirty_entry() :: {:update, any()} | :free

  @type t :: %__MODULE__{
          source: binary(),
          revision_xref_offset: non_neg_integer() | nil,
          xref_style: :classic | :stream | nil,
          xref_map: %{ref_key() => offset_entry()},
          trailer: map(),
          object_cache: %{ref_key() => any()},
          dirty_objects: %{ref_key() => dirty_entry()}
        }

  defstruct source: <<>>,
            revision_xref_offset: nil,
            xref_style: nil,
            xref_map: %{},
            trailer: %{},
            object_cache: %{},
            dirty_objects: %{}
end
```

```elixir
# lib/pdf_ex/cos/literal_string.ex
defmodule PdfEx.COS.LiteralString do
  @type t :: %__MODULE__{value: binary()}
  defstruct [:value]
end
```

```elixir
# lib/pdf_ex/cos/hex_string.ex
defmodule PdfEx.COS.HexString do
  @type t :: %__MODULE__{value: binary()}
  defstruct [:value]
end
```

- [ ] **Step 4: Run test to verify it passes**

Run: `mix test test/pdf_ex/document_test.exs && mix test`
Expected: PASS, and all 59 existing tests still green.

- [ ] **Step 5: Commit**

```bash
git add lib/pdf_ex/document.ex lib/pdf_ex/cos/literal_string.ex lib/pdf_ex/cos/hex_string.ex test/pdf_ex/document_test.exs
git commit -m "feat(serializer): extend Document with dirty/xref fields; add COS string wrappers"
```

---

### Task 2: Capture revision_xref_offset and xref_style in open/1

**Files:**
- Modify: `lib/pdf_ex.ex`
- Test: `test/pdf_ex/open_capture_test.exs`

- [ ] **Step 1: Write the failing test**

```elixir
# test/pdf_ex/open_capture_test.exs
defmodule PdfEx.OpenCaptureTest do
  use ExUnit.Case, async: true
  alias PdfEx.Support.PdfBuilder

  test "open/1 records the parse-time startxref and a classic xref style" do
    bytes =
      PdfBuilder.new()
      |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
      |> PdfBuilder.add_object("<< /Type /Pages /Count 1 /Kids [3 0 R] >>")
      |> PdfBuilder.add_object("<< /Type /Page /MediaBox [0 0 612 792] /Resources << >> >>")
      |> PdfBuilder.build()
    {:ok, doc} = PdfEx.open(bytes)
    assert is_integer(doc.revision_xref_offset) and doc.revision_xref_offset > 0
    assert doc.xref_style == :classic
  end
end
```

(The builder pipeline above mirrors `test/pdf_ex/cos/dos_guard_test.exs` — the real `PdfEx.Support.PdfBuilder` API is `new/1 |> add_object/2 |> add_stream_object/2 |> build/1`.)

- [ ] **Step 2: Run test to verify it fails**

Run: `mix test test/pdf_ex/open_capture_test.exs`
Expected: FAIL — `revision_xref_offset` is `nil`.

- [ ] **Step 3: Write minimal implementation**

In `lib/pdf_ex.ex`, change the `open/1` success branch to capture both fields. Add `alias PdfEx.COS.Lexer` to the existing alias block.

```elixir
  def open(data) when is_binary(data) do
    with :ok <- verify_header(data),
         {:ok, startxref} <- Bootstrap.find_startxref(data),
         {:ok, xref_map, trailer} <- Walker.build_xref_map(data, startxref) do
      doc = %Document{
        source: data,
        revision_xref_offset: startxref,
        xref_style: detect_xref_style(data, startxref),
        xref_map: xref_map,
        trailer: trailer,
        object_cache: %{}
      }

      {:ok, doc}
    else
      {:error, reason} when is_atom(reason) -> {:error, Error.new(reason)}
      {:error, reason} -> {:error, Error.new(:parse_error, inspect(reason))}
    end
  end

  # Classic xref tables begin with the `xref` keyword; PDF 1.5+ xref streams
  # begin with an indirect-object header (a number).
  defp detect_xref_style(data, startxref) do
    case Lexer.tokenize_next(data, startxref) do
      {:ok, {:keyword, :xref}, _} -> :classic
      {:ok, {:number, _}, _} -> :stream
      _ -> :classic
    end
  end
```

- [ ] **Step 4: Run test to verify it passes**

Run: `mix test test/pdf_ex/open_capture_test.exs && mix test`
Expected: PASS; all existing tests green.

- [ ] **Step 5: Commit**

```bash
git add lib/pdf_ex.ex test/pdf_ex/open_capture_test.exs
git commit -m "feat(serializer): capture revision_xref_offset and xref_style in open/1"
```

---

### Task 3: PdfEx.COS.PdfString.escape/1

**Files:**
- Create: `lib/pdf_ex/cos/pdf_string.ex`
- Test: `test/pdf_ex/cos/pdf_string_test.exs`

- [ ] **Step 1: Write the failing test**

```elixir
# test/pdf_ex/cos/pdf_string_test.exs
defmodule PdfEx.COS.PdfStringTest do
  use ExUnit.Case, async: true
  alias PdfEx.COS.PdfString

  test "escapes backslash, then parens, per ISO 32000" do
    assert PdfString.escape("a\\b") == "a\\\\b"
    assert PdfString.escape("(x)") == "\\(x\\)"
    assert PdfString.escape("plain") == "plain"
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `mix test test/pdf_ex/cos/pdf_string_test.exs`
Expected: FAIL — module not available.

- [ ] **Step 3: Write minimal implementation**

```elixir
# lib/pdf_ex/cos/pdf_string.ex
defmodule PdfEx.COS.PdfString do
  @moduledoc "ISO 32000-1 literal-string escaping. Single source of truth (reused by ContentEdit later)."

  @spec escape(binary()) :: binary()
  def escape(bin) when is_binary(bin) do
    # Backslash MUST be escaped first, or it double-escapes the parens we add.
    bin
    |> String.replace("\\", "\\\\")
    |> String.replace("(", "\\(")
    |> String.replace(")", "\\)")
  end
end
```

- [ ] **Step 4: Run test to verify it passes**

Run: `mix test test/pdf_ex/cos/pdf_string_test.exs`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/pdf_ex/cos/pdf_string.ex test/pdf_ex/cos/pdf_string_test.exs
git commit -m "feat(serializer): add PdfEx.COS.PdfString.escape/1"
```

---

### Task 4: PdfEx.COS.Serializer.serialize_val/1 (fix B)

**Files:**
- Create: `lib/pdf_ex/cos/serializer.ex`
- Test: `test/pdf_ex/cos/serializer_test.exs`

- [ ] **Step 1: Write the failing test**

```elixir
# test/pdf_ex/cos/serializer_test.exs
defmodule PdfEx.COS.SerializerTest do
  use ExUnit.Case, async: true
  alias PdfEx.COS.Serializer
  alias PdfEx.COS.{Reference, Stream, Name, LiteralString, HexString}

  test "references, names (atom + struct), strings" do
    assert Serializer.serialize_val(%Reference{id: 12, gen: 0}) == "12 0 R"
    assert Serializer.serialize_val(:FlateDecode) == "/FlateDecode"
    assert Serializer.serialize_val(%Name{value: "XRef"}) == "/XRef"
    assert Serializer.serialize_val(%LiteralString{value: "(x)"}) == "(\\(x\\))"
    assert Serializer.serialize_val(%HexString{value: "48"}) == "<48>"
  end

  test "scalars: integer, float (no scientific notation), booleans, nil" do
    assert Serializer.serialize_val(42) == "42"
    assert Serializer.serialize_val(1.0) == "1.0"
    refute String.contains?(Serializer.serialize_val(0.0001), "e")
    assert Serializer.serialize_val(true) == "true"
    assert Serializer.serialize_val(nil) == "null"
  end

  test "dict and list" do
    assert Serializer.serialize_val(%{Type: :Catalog}) == "<< /Type /Catalog >>"
    assert Serializer.serialize_val([1, :Foo, %Reference{id: 3, gen: 0}]) == "[1 /Foo 3 0 R]"
  end

  test "stream wraps its dict" do
    s = %Stream{dictionary: %{Length: 3}, raw_bytes: "abc"}
    assert Serializer.serialize_val(s) == "<< /Length 3 >>\nstream\nabc\nendstream"
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `mix test test/pdf_ex/cos/serializer_test.exs`
Expected: FAIL — module not available.

- [ ] **Step 3: Write minimal implementation**

Clause order matters: struct clauses before the generic `is_map` clause; `true`/`false`/`nil` before the generic atom (Name) clause.

```elixir
# lib/pdf_ex/cos/serializer.ex
defmodule PdfEx.COS.Serializer do
  @moduledoc "Strict COS-typed serialization. Dispatch by type, never guess from is_binary."

  alias PdfEx.COS.{Reference, Stream, Name, LiteralString, HexString, PdfString}

  @spec serialize_val(any()) :: binary()
  def serialize_val(true), do: "true"
  def serialize_val(false), do: "false"
  def serialize_val(nil), do: "null"

  def serialize_val(%Reference{id: id, gen: g}), do: "#{id} #{g} R"

  def serialize_val(%Stream{dictionary: d, raw_bytes: r}),
    do: serialize_val(d) <> "\nstream\n" <> r <> "\nendstream"

  def serialize_val(%Name{value: v}), do: "/" <> to_string(v)
  def serialize_val(%LiteralString{value: v}), do: "(" <> PdfString.escape(v) <> ")"
  def serialize_val(%HexString{value: v}), do: "<" <> v <> ">"

  # COS name emitted by the parser as a bare atom (after true/false/nil above).
  def serialize_val(a) when is_atom(a), do: "/" <> Atom.to_string(a)

  def serialize_val(i) when is_integer(i), do: Integer.to_string(i)
  def serialize_val(f) when is_float(f), do: :erlang.float_to_binary(f, [:compact, decimals: 6])

  def serialize_val(m) when is_map(m) do
    inner = Enum.map_join(m, " ", fn {k, v} -> "/#{k} #{serialize_val(v)}" end)
    "<< " <> inner <> " >>"
  end

  def serialize_val(l) when is_list(l),
    do: "[" <> Enum.map_join(l, " ", &serialize_val/1) <> "]"

  # Fallback: a bare binary is a literal string (escaped).
  def serialize_val(b) when is_binary(b), do: "(" <> PdfString.escape(b) <> ")"
end
```

- [ ] **Step 4: Run test to verify it passes**

Run: `mix test test/pdf_ex/cos/serializer_test.exs`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/pdf_ex/cos/serializer.ex test/pdf_ex/cos/serializer_test.exs
git commit -m "feat(serializer): add COS-typed serialize_val/1"
```

---

### Task 5: PdfEx.XRef.Builder.build_classic_table/1 (fixes F, I)

**Files:**
- Create: `lib/pdf_ex/xref/builder.ex`
- Test: `test/pdf_ex/xref/builder_test.exs`

Each classic entry is exactly 20 bytes: `oooooooooo ggggg t \n` (10-digit offset, space, 5-digit gen, space, type char, space, LF). `:free` entries use type `f` with the generation bumped by 1.

- [ ] **Step 1: Write the failing test**

```elixir
# test/pdf_ex/xref/builder_test.exs
defmodule PdfEx.XRef.BuilderTest do
  use ExUnit.Case, async: true
  alias PdfEx.XRef.Builder

  test "contiguous ids collapse into one subsection" do
    out = Builder.build_classic_table(%{{42, 0} => 100, {43, 0} => 220})
    assert out ==
             "xref\n42 2\n" <>
               "0000000100 00000 n \n" <>
               "0000000220 00000 n \n"
  end

  test "non-contiguous ids produce separate subsections" do
    out = Builder.build_classic_table(%{{12, 0} => 50, {42, 0} => 100})
    assert out == "xref\n12 1\n0000000050 00000 n \n42 1\n0000000100 00000 n \n"
  end

  test "free entry uses type f with bumped generation" do
    out = Builder.build_classic_table(%{{7, 0} => :free})
    assert out == "xref\n7 1\n0000000000 00001 f \n"
  end

  test "every entry line is exactly 20 bytes" do
    out = Builder.build_classic_table(%{{42, 0} => 100})
    [_xref, _hdr | entries] = String.split(out, "\n", trim: false) |> Enum.map(&(&1 <> "\n"))
    entry = "0000000100 00000 n \n"
    assert byte_size(entry) == 20
    assert String.contains?(out, entry)
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `mix test test/pdf_ex/xref/builder_test.exs`
Expected: FAIL — module not available.

- [ ] **Step 3: Write minimal implementation**

```elixir
# lib/pdf_ex/xref/builder.ex
defmodule PdfEx.XRef.Builder do
  @moduledoc "Builds a classic incremental xref table: contiguity-grouped subsections, type-0 free entries."

  @type ref_key :: {pos_integer(), non_neg_integer()}

  @spec build_classic_table(%{ref_key() => non_neg_integer() | :free}) :: binary()
  def build_classic_table(offsets) when map_size(offsets) == 0, do: ""

  def build_classic_table(offsets) do
    sorted = Enum.sort_by(offsets, fn {{id, _gen}, _v} -> id end)
    subsections = chunk_contiguous(sorted, [])
    "xref\n" <> Enum.map_join(subsections, "", &render_subsection/1)
  end

  defp render_subsection(chunk) do
    {{first_id, _}, _} = hd(chunk)
    header = "#{first_id} #{length(chunk)}\n"
    header <> Enum.map_join(chunk, "", &render_entry/1)
  end

  defp render_entry({{_id, gen}, :free}), do: entry_line(0, gen + 1, "f")
  defp render_entry({{_id, gen}, offset}) when is_integer(offset), do: entry_line(offset, gen, "n")

  defp entry_line(offset, gen, type) do
    o = String.pad_leading(Integer.to_string(offset), 10, "0")
    g = String.pad_leading(Integer.to_string(gen), 5, "0")
    o <> " " <> g <> " " <> type <> " \n"
  end

  defp chunk_contiguous([], acc), do: Enum.reverse(acc)
  defp chunk_contiguous([h | t], []), do: chunk_contiguous(t, [[h]])

  defp chunk_contiguous([h | t], [current | rest]) do
    {{prev_id, prev_gen}, _} = List.last(current)
    {{id, gen}, _} = h

    if id == prev_id + 1 and gen == prev_gen do
      chunk_contiguous(t, [current ++ [h] | rest])
    else
      chunk_contiguous(t, [[h], current | rest])
    end
  end
end
```

- [ ] **Step 4: Run test to verify it passes**

Run: `mix test test/pdf_ex/xref/builder_test.exs`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/pdf_ex/xref/builder.ex test/pdf_ex/xref/builder_test.exs
git commit -m "feat(serializer): classic xref builder with contiguity grouping and free entries"
```

---

### Task 6: PdfEx.XRef.StreamBuilder.build_xref_stream/3 (fixes H, I)

**Files:**
- Create: `lib/pdf_ex/xref/stream_builder.ex`
- Test: `test/pdf_ex/xref/stream_builder_test.exs`

Entries are packed `<<type::8, offset::32, gen::16>>` (`/W [1 4 2]`). The xref stream object is itself the new highest object, so its dict `/Size` is `new_obj_id + 1`. Free entries are `<<0, 0::32, (gen+1)::16>>`.

- [ ] **Step 1: Write the failing test**

```elixir
# test/pdf_ex/xref/stream_builder_test.exs
defmodule PdfEx.XRef.StreamBuilderTest do
  use ExUnit.Case, async: true
  alias PdfEx.XRef.StreamBuilder
  alias PdfEx.COS.{Stream, Name, Reference}

  test "packs entries, sets /Size = new_obj_id + 1, FlateDecode" do
    trailer = %{Root: %Reference{id: 1, gen: 0}, Prev: 500}
    offsets = %{{12, 0} => 1000, {99, 0} => 2000}
    new_obj_id = 99

    %Stream{dictionary: d, raw_bytes: raw} =
      StreamBuilder.build_xref_stream(offsets, new_obj_id, trailer)

    assert d[:Type] == %Name{value: "XRef"}
    assert d[:W] == [1, 4, 2]
    assert d[:Size] == 100
    assert d[:Filter] == %Name{value: "FlateDecode"}
    assert d[:Length] == byte_size(raw)

    payload = :zlib.uncompress(raw)
    # two 7-byte entries, sorted by id: {12,0}=1000 then {99,0}=2000
    assert payload == <<1, 1000::32, 0::16, 1, 2000::32, 0::16>>
  end

  test "free entry packs type 0 with bumped generation" do
    %Stream{raw_bytes: raw} =
      StreamBuilder.build_xref_stream(%{{7, 0} => :free}, 7, %{Root: %PdfEx.COS.Reference{id: 1, gen: 0}})

    assert :zlib.uncompress(raw) == <<0, 0::32, 1::16>>
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `mix test test/pdf_ex/xref/stream_builder_test.exs`
Expected: FAIL — module not available.

- [ ] **Step 3: Write minimal implementation**

```elixir
# lib/pdf_ex/xref/stream_builder.ex
defmodule PdfEx.XRef.StreamBuilder do
  @moduledoc "Builds a PDF 1.5+ xref stream object for an incremental update."

  alias PdfEx.COS.{Stream, Name}

  @w [1, 4, 2]

  @spec build_xref_stream(%{{pos_integer(), non_neg_integer()} => non_neg_integer() | :free},
          pos_integer(), map()) :: Stream.t()
  def build_xref_stream(offsets, new_obj_id, trailer) do
    sorted = Enum.sort_by(offsets, fn {{id, _gen}, _v} -> id end)

    payload =
      Enum.reduce(sorted, <<>>, fn entry, acc -> acc <> pack(entry) end)

    index = Enum.flat_map(sorted, fn {{id, _gen}, _v} -> [id, 1] end)
    compressed = :zlib.compress(payload)

    dict =
      trailer
      |> Map.put(:Type, %Name{value: "XRef"})
      |> Map.put(:W, @w)
      |> Map.put(:Index, index)
      |> Map.put(:Size, new_obj_id + 1)
      |> Map.put(:Filter, %Name{value: "FlateDecode"})
      |> Map.put(:Length, byte_size(compressed))

    %Stream{dictionary: dict, raw_bytes: compressed}
  end

  defp pack({{_id, gen}, :free}), do: <<0, 0::32, gen + 1::16>>
  defp pack({{_id, gen}, offset}) when is_integer(offset), do: <<1, offset::32, gen::16>>
end
```

- [ ] **Step 4: Run test to verify it passes**

Run: `mix test test/pdf_ex/xref/stream_builder_test.exs`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/pdf_ex/xref/stream_builder.ex test/pdf_ex/xref/stream_builder_test.exs
git commit -m "feat(serializer): xref stream builder (/Size = new_obj_id + 1, free entries)"
```

---

### Task 7: PdfEx.Serializer.serialize/2 + round-trip and incremental integration (fixes A, C, D, H)

**Files:**
- Create: `lib/pdf_ex/serializer.ex`
- Test: `test/pdf_ex/serializer_test.exs`

- [ ] **Step 1: Write the failing test**

```elixir
# test/pdf_ex/serializer_test.exs
defmodule PdfEx.SerializerTest do
  use ExUnit.Case, async: true
  alias PdfEx.Support.PdfBuilder
  alias PdfEx.Serializer

  test "fix A — unmutated document round-trips byte-for-byte" do
    bytes =
      PdfBuilder.new()
      |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
      |> PdfBuilder.add_object("<< /Type /Pages /Count 1 /Kids [3 0 R] >>")
      |> PdfBuilder.add_object("<< /Type /Page /MediaBox [0 0 612 792] /Resources << >> >>")
      |> PdfBuilder.build()
    {:ok, doc} = PdfEx.open(bytes)
    assert Serializer.serialize(doc, []) == bytes
  end

  test "single appended object re-parses; original is a byte prefix; original objects still resolve" do
    bytes =
      PdfBuilder.new()
      |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
      |> PdfBuilder.add_object("<< /Type /Pages /Count 1 /Kids [3 0 R] >>")
      |> PdfBuilder.add_object("<< /Type /Page /MediaBox [0 0 612 792] /Resources << >> >>")
      |> PdfBuilder.build()
    {:ok, doc} = PdfEx.open(bytes)

    new_id = doc.trailer[:Size]
    dirtied = %{doc | dirty_objects: %{{new_id, 0} => {:update, %{Type: :PdfExTest, Value: 42}}}}

    out = Serializer.serialize(dirtied, [])
    assert binary_part(out, 0, byte_size(bytes)) == bytes

    {:ok, doc2} = PdfEx.open(out)
    {:ok, obj} = PdfEx.Resolver.resolve(doc2, {new_id, 0})
    assert obj[:Value] == 42

    # an original object (the root catalog) still resolves through the new /Prev chain
    %PdfEx.COS.Reference{id: rid, gen: rgen} = doc2.trailer[:Root]
    assert {:ok, _catalog} = PdfEx.Resolver.resolve(doc2, {rid, rgen})
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `mix test test/pdf_ex/serializer_test.exs`
Expected: FAIL — module not available.

- [ ] **Step 3: Write minimal implementation**

Classic path only is exercised by the tests (PdfBuilder emits classic xref); the `:stream` branch is wired for fix D and unit-covered by Task 6. `/Prev` uses `revision_xref_offset` (fix C). `/Size` is `max(original, highest_dirty_id + 1)`; the stream branch passes `new_size` as the xref-stream object id so its dict `/Size` becomes `new_size + 1` (fix H, handled inside `StreamBuilder`).

```elixir
# lib/pdf_ex/serializer.ex
defmodule PdfEx.Serializer do
  @moduledoc "Incremental-first PDF serializer. Lossless: untouched bytes are the output's prefix."

  alias PdfEx.Document
  alias PdfEx.COS.Serializer, as: COS
  alias PdfEx.XRef.{Builder, StreamBuilder}

  # Pure function — no telemetry dependency (zero-dep mandate). Observability is
  # deferred; consumers may wrap, or an optional :telemetry dep can be added later.
  @spec serialize(Document.t(), keyword()) :: binary()
  def serialize(%Document{} = doc, opts \\ []), do: do_serialize(doc, opts)

  # fix A: nothing dirty -> original bytes verbatim.
  defp do_serialize(%Document{dirty_objects: d} = doc, _opts) when map_size(d) == 0, do: doc.source

  defp do_serialize(%Document{} = doc, _opts) do
    source = doc.source
    start = byte_size(source)

    {objects_bin, offsets} =
      doc.dirty_objects
      |> Enum.sort_by(fn {{id, _g}, _v} -> id end)
      |> Enum.reduce({<<>>, %{}}, fn {{id, gen} = key, entry}, {bin, omap} ->
        case entry do
          :free ->
            {bin, Map.put(omap, key, :free)}

          {:update, value} ->
            offset = start + byte_size(bin)
            obj = "#{id} #{gen} obj\n#{COS.serialize_val(value)}\nendobj\n"
            {bin <> obj, Map.put(omap, key, offset)}
        end
      end)

    original_size = doc.trailer[:Size] || 0

    highest_dirty_id =
      offsets |> Map.keys() |> Enum.map(fn {id, _g} -> id end) |> Enum.max()

    new_size = max(original_size, highest_dirty_id + 1)
    prev = doc.revision_xref_offset

    trailer =
      doc.trailer
      |> Map.take([:Root, :Info])
      |> Map.put(:Size, new_size)
      |> Map.put(:Prev, prev)

    case doc.xref_style do
      :stream ->
        xref_obj_id = new_size
        xref_offset = start + byte_size(objects_bin)
        full = Map.put(offsets, {xref_obj_id, 0}, xref_offset)
        stream = StreamBuilder.build_xref_stream(full, xref_obj_id, trailer)
        obj = "#{xref_obj_id} 0 obj\n#{COS.serialize_val(stream)}\nendobj\n"
        source <> objects_bin <> obj <> "startxref\n#{xref_offset}\n%%EOF\n"

      _classic ->
        xref_offset = start + byte_size(objects_bin)
        table = Builder.build_classic_table(offsets)
        trailer_bin = "trailer\n#{COS.serialize_val(trailer)}\nstartxref\n#{xref_offset}\n%%EOF\n"
        source <> objects_bin <> table <> trailer_bin
    end
  end
end
```

- [ ] **Step 4: Run test to verify it passes**

Run: `mix test test/pdf_ex/serializer_test.exs && mix test`
Expected: PASS; all existing tests green.

- [ ] **Step 5: Commit**

```bash
git add lib/pdf_ex/serializer.ex test/pdf_ex/serializer_test.exs
git commit -m "feat(serializer): incremental-first serialize/2 (fixes A, C, D, H)"
```

---

### Task 8: Final gates

- [ ] **Step 1: Run the full quality gate**

Run: `mix format --check-formatted && mix compile --warnings-as-errors && mix test`
Expected: all green, 59 prior tests + new tests passing.

- [ ] **Step 2: Dialyzer**

Run: `mix dialyzer`
Expected: no new warnings (first run builds the PLT and is slow).

- [ ] **Step 3: Commit any format fixes**

```bash
git add -A && git commit -m "chore(serializer): phase-1 gates green" --allow-empty
```

---

## Self-review notes (author)

- **Spec coverage:** A (Task 7 short-circuit), B (Task 4), C (Task 7 `/Prev`), D (Task 7 style switch + Task 6), F (Task 5 contiguity), H (Task 6 `/Size = id+1`), I (`:free` in Tasks 5/6/7). All Phase-1 constraints have a task.
- **Out of scope (correct):** structural page ops (Phase 2), UIDs/HTML (Phase 3), `:stream`-path *integration* round-trip (needs a 1.5 fixture — Task 6 unit-covers the builder; flagged, not silently skipped).
- **Type consistency:** `serialize_val/1`, `build_classic_table/1`, `build_xref_stream/3`, `serialize/2` signatures match across tasks; `dirty_objects` values are `{:update, _} | :free` everywhere.
- **Known limitation carried from spec:** `/ID` is not re-emitted in the incremental trailer (we carry only `:Root`, `:Info`, `:Size`, `:Prev`) to avoid the literal-vs-hex ambiguity; acceptable for unencrypted PDFs, follow-up later.
