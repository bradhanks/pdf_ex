# Phase 2 — Structural Page Operations — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add `PdfEx.Editor` insert/delete/reorder page operations that mutate the page tree via `dirty_objects` deltas, exercising Phase 1's incremental serializer end-to-end.

**Architecture:** Pure functions over `%Document{}` — no processes. `PdfEx.Editor` orchestrates; traversal stays in `PdfEx.PageTree` (new ref-level walker that records ancestor chains); export is Phase 1's `PdfEx.Serializer.serialize/2`. `PdfEx.Resolver` gains a dirty-objects overlay so reads reflect pending edits (required for chained edits and the spec's "hot reads are stateless projections" stance).

**Tech Stack:** Elixir, ExUnit + existing `PdfEx.Support.PdfBuilder`. No new deps.

**Spec:** `docs/superpowers/specs/phase-2/2026-06-07-pdf_ex_idm_architecture.md`.

**Conventions carried from Phase 1 (do not relitigate):**
- `dirty_objects :: %{ref_key => {:update, value} | :free}`; `ref_key :: {id, gen}`.
- Parser emits known COS names as atoms; `/Kids` entries are `%PdfEx.COS.Reference{id:, gen:}` structs.
- Errors are `{:error, %PdfEx.Error{}}` via `Error.new(reason)` — never raise.
- After a `:free` is serialized, the classic xref writes gen+1, so a re-opened doc shows `xref_map[{id, gen + 1}] == :free` (the old `{id, gen}` entry survives from the previous revision — that is correct PDF semantics).

**Documented limitations (acceptable for Phase 2, note in moduledoc):**
- `reorder_pages/2` on a *nested* tree flattens all pages under the root `/Pages` node and frees intermediate nodes. Pages that relied on attributes *inherited from those intermediate nodes* (MediaBox/Resources/Rotate) lose them — materializing inherited attributes is a follow-up. Flat trees (the common case) get a minimal one-object rewrite.
- `insert_page/3` takes a ref to an *existing* page object (typically one the caller staged in `dirty_objects`); the Editor sets its `/Parent`. A page-construction convenience API is Tier 2.

---

## File structure

- Modify: `lib/pdf_ex/resolver.ex` — dirty-objects overlay in `do_resolve/3`.
- Modify: `lib/pdf_ex/page_tree.ex` — add `walk_refs/1`, `root_pages_ref/1`.
- Create: `lib/pdf_ex/editor.ex` — `delete_page/2`, `insert_page/3`, `reorder_pages/2`.
- Create: `test/support/pdf_fixtures.ex` — shared multi-page fixtures.
- Tests: `test/pdf_ex/resolver_dirty_test.exs`, `test/pdf_ex/page_tree_refs_test.exs`, `test/pdf_ex/editor_test.exs` (split per-op describes).

---

### Task 1: Resolver dirty-objects overlay

**Files:**
- Modify: `lib/pdf_ex/resolver.ex`
- Test: `test/pdf_ex/resolver_dirty_test.exs`

- [ ] **Step 1: Write the failing test**

```elixir
# test/pdf_ex/resolver_dirty_test.exs
defmodule PdfEx.ResolverDirtyTest do
  use ExUnit.Case, async: true
  alias PdfEx.Support.PdfBuilder
  alias PdfEx.Resolver

  defp open_one_object! do
    bytes =
      PdfBuilder.new()
      |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
      |> PdfBuilder.add_object("<< /Type /Pages /Count 0 /Kids [] >>")
      |> PdfBuilder.build()

    {:ok, doc} = PdfEx.open(bytes)
    doc
  end

  test "a {:update, value} dirty entry wins over the parsed object" do
    doc = open_one_object!()
    dirtied = %{doc | dirty_objects: %{{2, 0} => {:update, %{Type: :Pages, Count: 9}}}}
    assert {:ok, %{Count: 9}} = Resolver.resolve(dirtied, {2, 0})
  end

  test "a :free dirty entry resolves as a free-object error" do
    doc = open_one_object!()
    dirtied = %{doc | dirty_objects: %{{2, 0} => :free}}
    assert {:error, {:free_object, {2, 0}}} = Resolver.resolve(dirtied, {2, 0})
  end

  test "untouched objects resolve from source as before" do
    doc = open_one_object!()
    dirtied = %{doc | dirty_objects: %{{2, 0} => :free}}
    assert {:ok, %{Type: :Catalog}} = Resolver.resolve(dirtied, {1, 0})
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `mix test test/pdf_ex/resolver_dirty_test.exs`
Expected: FAIL — the `{:update, ...}` test resolves the *original* `Count: 0` dict; the `:free` test returns `{:ok, _}`.

- [ ] **Step 3: Write minimal implementation**

In `lib/pdf_ex/resolver.ex`, replace `do_resolve/3` (the non-depth-guard clause) with a dirty-first lookup:

```elixir
  defp do_resolve(doc, ref_key, depth) do
    case Map.get(doc.dirty_objects, ref_key) do
      {:update, value} ->
        {:ok, value}

      :free ->
        {:error, {:free_object, ref_key}}

      nil ->
        case Map.get(doc.object_cache, ref_key) do
          nil -> load(doc, ref_key, depth)
          cached -> {:ok, cached}
        end
    end
  end
```

Also update the moduledoc first paragraph to:

```elixir
  @moduledoc """
  Lazily resolves indirect PDF objects using the document's xref map.

  Pending edits win: a `dirty_objects` entry overlays the parsed object, so
  resolution always reflects the document *as edited* (`{:update, v}` returns
  `v`; `:free` is a `{:free_object, ref}` error).

  Results are NOT cached back into the document struct (it's immutable).
  Callers that need caching should maintain their own cache.
  """
```

- [ ] **Step 4: Run test to verify it passes**

Run: `mix test test/pdf_ex/resolver_dirty_test.exs && mix test`
Expected: PASS; full suite stays green (no existing test resolves a ref present in `dirty_objects`).

- [ ] **Step 5: Commit**

```bash
git add lib/pdf_ex/resolver.ex test/pdf_ex/resolver_dirty_test.exs
git commit -m "feat(editor): Resolver reads through dirty_objects overlay"
```

---

### Task 2: PageTree.walk_refs/1 and root_pages_ref/1

**Files:**
- Modify: `lib/pdf_ex/page_tree.ex`
- Create: `test/support/pdf_fixtures.ex`
- Test: `test/pdf_ex/page_tree_refs_test.exs`

- [ ] **Step 1: Create the shared fixtures module**

```elixir
# test/support/pdf_fixtures.ex
defmodule PdfEx.Support.PdfFixtures do
  @moduledoc """
  Multi-page PDF fixtures for editor tests. Pages are distinguishable by
  MediaBox width: page N in document order has width 100 + N.
  """

  alias PdfEx.Support.PdfBuilder

  @doc """
  Flat tree: catalog(1) -> pages(2) -> [page(3) page(4) page(5)], widths
  101/102/103. Page 5 carries content stream object 6 ("BT ET") so byte
  preservation of non-page-tree objects can be asserted.
  """
  def flat_three_page do
    PdfBuilder.new()
    |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
    |> PdfBuilder.add_object("<< /Type /Pages /Count 3 /Kids [3 0 R 4 0 R 5 0 R] >>")
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 101 792] /Resources << >> >>"
    )
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 102 792] /Resources << >> >>"
    )
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 103 792] /Resources << >> /Contents 6 0 R >>"
    )
    |> PdfBuilder.add_stream_object("BT ET")
    |> PdfBuilder.build()
  end

  @doc """
  Nested two-level tree:
  catalog(1) -> root pages(2, Count 3) -> [inner pages(3, Count 2) -> [page(4) page(5)], page(6)]
  Document order: 4, 5, 6 with widths 101/102/103.
  """
  def nested_three_page do
    PdfBuilder.new()
    |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
    |> PdfBuilder.add_object("<< /Type /Pages /Count 3 /Kids [3 0 R 6 0 R] >>")
    |> PdfBuilder.add_object("<< /Type /Pages /Parent 2 0 R /Count 2 /Kids [4 0 R 5 0 R] >>")
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 3 0 R /MediaBox [0 0 101 792] /Resources << >> >>"
    )
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 3 0 R /MediaBox [0 0 102 792] /Resources << >> >>"
    )
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 103 792] /Resources << >> >>"
    )
    |> PdfBuilder.build()
  end

  @doc "Single-page doc for the cannot-delete-last-page guard."
  def one_page do
    PdfBuilder.new()
    |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
    |> PdfBuilder.add_object("<< /Type /Pages /Count 1 /Kids [3 0 R] >>")
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 101 792] /Resources << >> >>"
    )
    |> PdfBuilder.build()
  end

  @doc "Ordered MediaBox widths of a doc — the page-order fingerprint."
  def page_widths(doc) do
    {:ok, pages} = PdfEx.pages(doc)
    Enum.map(pages, fn p -> Enum.at(p.mediabox, 2) end)
  end
end
```

- [ ] **Step 2: Write the failing test**

```elixir
# test/pdf_ex/page_tree_refs_test.exs
defmodule PdfEx.PageTreeRefsTest do
  use ExUnit.Case, async: true
  alias PdfEx.Support.PdfFixtures
  alias PdfEx.PageTree

  test "root_pages_ref finds the catalog's /Pages node" do
    {:ok, doc} = PdfEx.open(PdfFixtures.flat_three_page())
    assert {:ok, {2, 0}} = PageTree.root_pages_ref(doc)
  end

  test "flat tree: ordered refs, each with ancestors [root]" do
    {:ok, doc} = PdfEx.open(PdfFixtures.flat_three_page())
    {:ok, entries} = PageTree.walk_refs(doc)

    assert Enum.map(entries, & &1.ref) == [{3, 0}, {4, 0}, {5, 0}]
    assert Enum.all?(entries, &(&1.ancestors == [{2, 0}]))
  end

  test "nested tree: ancestors are nearest-first chains" do
    {:ok, doc} = PdfEx.open(PdfFixtures.nested_three_page())
    {:ok, entries} = PageTree.walk_refs(doc)

    assert Enum.map(entries, & &1.ref) == [{4, 0}, {5, 0}, {6, 0}]
    assert Enum.map(entries, & &1.ancestors) == [
             [{3, 0}, {2, 0}],
             [{3, 0}, {2, 0}],
             [{2, 0}]
           ]
  end

  test "doc without a page tree errors" do
    bytes =
      PdfEx.Support.PdfBuilder.new()
      |> PdfEx.Support.PdfBuilder.add_object("<< /Type /Catalog >>")
      |> PdfEx.Support.PdfBuilder.build()

    {:ok, doc} = PdfEx.open(bytes)
    assert {:error, :cannot_walk_page_tree} = PageTree.walk_refs(doc)
  end
end
```

- [ ] **Step 3: Run test to verify it fails**

Run: `mix test test/pdf_ex/page_tree_refs_test.exs`
Expected: FAIL — `walk_refs/1` and `root_pages_ref/1` undefined.

- [ ] **Step 4: Write minimal implementation**

Add to `lib/pdf_ex/page_tree.ex` (after `walk_pages/1`; reuses the existing `@max_depth`):

```elixir
  @type ref_entry :: %{ref: Document.ref_key(), ancestors: [Document.ref_key()]}

  @doc """
  Ordered page refs with their ancestor /Pages chains (nearest parent first,
  root last). The structural counterpart of `walk_pages/1` — used by
  `PdfEx.Editor` to know which nodes to dirty for a given page.
  """
  @spec walk_refs(Document.t()) :: {:ok, [ref_entry()]} | {:error, :cannot_walk_page_tree}
  def walk_refs(%Document{} = doc) do
    with {:ok, root_ref} <- root_pages_ref(doc),
         {:ok, root} <- Resolver.resolve(doc, root_ref) do
      {:ok, collect_refs(doc, root, [root_ref], 0)}
    else
      _ -> {:error, :cannot_walk_page_tree}
    end
  end

  @doc "The catalog's /Pages node as a ref_key."
  @spec root_pages_ref(Document.t()) ::
          {:ok, Document.ref_key()} | {:error, :cannot_walk_page_tree}
  def root_pages_ref(%Document{} = doc) do
    with %Reference{id: id, gen: gen} <- doc.trailer[:Root],
         {:ok, catalog} <- Resolver.resolve(doc, {id, gen}),
         %Reference{id: pid, gen: pgen} <- catalog[:Pages] do
      {:ok, {pid, pgen}}
    else
      _ -> {:error, :cannot_walk_page_tree}
    end
  end

  defp collect_refs(_doc, _node, _ancestors, depth) when depth >= @max_depth, do: []

  defp collect_refs(doc, node, ancestors, depth) when is_map(node) do
    case node[:Type] do
      :Pages ->
        Enum.flat_map(node[:Kids] || [], fn
          %Reference{id: id, gen: gen} ->
            kid_key = {id, gen}

            case Resolver.resolve(doc, kid_key) do
              {:ok, kid} when is_map(kid) -> kid_refs(doc, kid, kid_key, ancestors, depth)
              _ -> []
            end

          _ ->
            []
        end)

      _ ->
        []
    end
  end

  defp collect_refs(_doc, _node, _ancestors, _depth), do: []

  defp kid_refs(doc, kid, kid_key, ancestors, depth) do
    cond do
      is_struct(kid) -> []
      kid[:Type] == :Page -> [%{ref: kid_key, ancestors: ancestors}]
      kid[:Type] == :Pages -> collect_refs(doc, kid, [kid_key | ancestors], depth + 1)
      true -> []
    end
  end
```

- [ ] **Step 5: Run test to verify it passes**

Run: `mix test test/pdf_ex/page_tree_refs_test.exs && mix test`
Expected: PASS; full suite green.

- [ ] **Step 6: Commit**

```bash
git add lib/pdf_ex/page_tree.ex test/support/pdf_fixtures.ex test/pdf_ex/page_tree_refs_test.exs
git commit -m "feat(editor): PageTree.walk_refs/1 with ancestor chains; shared multi-page fixtures"
```

---

### Task 3: Editor.delete_page/2

**Files:**
- Create: `lib/pdf_ex/editor.ex`
- Test: `test/pdf_ex/editor_test.exs`

- [ ] **Step 1: Write the failing test**

```elixir
# test/pdf_ex/editor_test.exs
defmodule PdfEx.EditorTest do
  use ExUnit.Case, async: true
  alias PdfEx.Support.PdfFixtures
  alias PdfEx.{Editor, Serializer, Resolver}

  describe "delete_page/2" do
    test "flat delete: serializes, re-parses, page gone, original is prefix, page freed" do
      bytes = PdfFixtures.flat_three_page()
      {:ok, doc} = PdfEx.open(bytes)

      {:ok, doc2} = Editor.delete_page(doc, 2)

      # Only page-tree nodes are dirty: parent updated, page freed.
      assert doc2.dirty_objects == %{
               {2, 0} => {:update, elem(Resolver.resolve(doc2, {2, 0}), 1)},
               {4, 0} => :free
             }

      out = Serializer.serialize(doc2, [])
      assert binary_part(out, 0, byte_size(bytes)) == bytes

      {:ok, reopened} = PdfEx.open(out)
      assert {:ok, 2} = PdfEx.page_count(reopened)
      assert PdfFixtures.page_widths(reopened) == [101, 103]
      # Freeing bumps the generation in the new xref section.
      assert reopened.xref_map[{4, 1}] == :free
    end

    test "non-page-tree objects are byte-preserved after delete" do
      bytes = PdfFixtures.flat_three_page()
      {:ok, doc} = PdfEx.open(bytes)
      {:ok, doc2} = Editor.delete_page(doc, 2)
      {:ok, reopened} = PdfEx.open(Serializer.serialize(doc2, []))

      assert {:ok, %PdfEx.COS.Stream{raw_bytes: "BT ET"}} = Resolver.resolve(reopened, {6, 0})
    end

    test "nested tree: every ancestor /Count decrements" do
      {:ok, doc} = PdfEx.open(PdfFixtures.nested_three_page())

      # Page 1 lives under inner pages(3) under root pages(2).
      {:ok, doc2} = Editor.delete_page(doc, 1)
      {:ok, reopened} = PdfEx.open(Serializer.serialize(doc2, []))

      {:ok, inner} = Resolver.resolve(reopened, {3, 0})
      {:ok, root} = Resolver.resolve(reopened, {2, 0})
      assert inner[:Count] == 1
      assert root[:Count] == 2
      assert PdfFixtures.page_widths(reopened) == [102, 103]
    end

    test "cannot delete the last page" do
      {:ok, doc} = PdfEx.open(PdfFixtures.one_page())
      assert {:error, %PdfEx.Error{reason: :cannot_delete_last_page}} =
               Editor.delete_page(doc, 1)
    end

    test "out-of-range index errors" do
      {:ok, doc} = PdfEx.open(PdfFixtures.flat_three_page())
      assert {:error, %PdfEx.Error{reason: :page_index_out_of_range}} =
               Editor.delete_page(doc, 4)
    end
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `mix test test/pdf_ex/editor_test.exs`
Expected: FAIL — `PdfEx.Editor` not available.

- [ ] **Step 3: Write minimal implementation**

```elixir
# lib/pdf_ex/editor.ex
defmodule PdfEx.Editor do
  @moduledoc """
  Structural page operations: delete, insert, reorder.

  Pure functions: each operation returns a new `%Document{}` whose
  `dirty_objects` carries only page-tree deltas; export is
  `PdfEx.Serializer.serialize/2`.

  Reads go through `PdfEx.Resolver`, which overlays `dirty_objects`, so
  operations compose: edit, then edit the edited document again.
  """

  alias PdfEx.{Document, Error, PageTree, Resolver}
  alias PdfEx.COS.Reference

  @spec delete_page(Document.t(), pos_integer()) :: {:ok, Document.t()} | {:error, Error.t()}
  def delete_page(%Document{} = doc, index) when is_integer(index) and index >= 1 do
    with {:ok, entries} <- walk(doc),
         :ok <- in_range(index, length(entries)),
         :ok <- not_last(entries) do
      %{ref: page_ref, ancestors: [parent_ref | higher]} = Enum.at(entries, index - 1)
      {:ok, parent} = Resolver.resolve(doc, parent_ref)

      old_kids = parent[:Kids] || []
      new_kids = Enum.reject(old_kids, &same_ref?(&1, page_ref))

      new_parent =
        parent
        |> Map.put(:Kids, new_kids)
        |> Map.put(:Count, count_of(parent, old_kids) - 1)

      dirty =
        doc.dirty_objects
        |> Map.put(parent_ref, {:update, new_parent})
        |> bump_counts(doc, higher, -1)
        |> Map.put(page_ref, :free)

      {:ok, %{doc | dirty_objects: dirty}}
    end
  end

  def delete_page(%Document{}, _index), do: {:error, Error.new(:page_index_out_of_range)}

  # ---------------------------------------------------------------------------
  # Private
  # ---------------------------------------------------------------------------

  defp walk(doc) do
    case PageTree.walk_refs(doc) do
      {:ok, entries} -> {:ok, entries}
      {:error, reason} -> {:error, Error.new(reason)}
    end
  end

  defp in_range(index, count) when index <= count, do: :ok
  defp in_range(_, _), do: {:error, Error.new(:page_index_out_of_range)}

  defp not_last([_only]), do: {:error, Error.new(:cannot_delete_last_page)}
  defp not_last(_), do: :ok

  defp count_of(node, kids), do: node[:Count] || length(kids)

  # Adjust /Count on every higher ancestor, reading through both the
  # in-progress dirty accumulator and the document's existing overlay.
  defp bump_counts(dirty, doc, refs, delta) do
    Enum.reduce(refs, dirty, fn ref, acc ->
      node =
        case Map.get(acc, ref) do
          {:update, value} ->
            value

          _ ->
            {:ok, value} = Resolver.resolve(doc, ref)
            value
        end

      Map.put(acc, ref, {:update, Map.update(node, :Count, delta, &(&1 + delta))})
    end)
  end

  defp same_ref?(%Reference{id: id, gen: gen}, {id, gen}), do: true
  defp same_ref?(_, _), do: false
end
```

Note for the first assertion in the flat-delete test: `Resolver.resolve(doc2, {2, 0})` returns the *dirty* parent because of Task 1's overlay — the assertion checks the dirty map is exactly `%{parent => {:update, current}, page => :free}` without restating the dict literal.

- [ ] **Step 4: Run test to verify it passes**

Run: `mix test test/pdf_ex/editor_test.exs && mix test`
Expected: PASS; full suite green.

- [ ] **Step 5: Commit**

```bash
git add lib/pdf_ex/editor.ex test/pdf_ex/editor_test.exs
git commit -m "feat(editor): delete_page/2 with ancestor /Count maintenance and lossless :free"
```

---

### Task 4: Editor.insert_page/3

**Files:**
- Modify: `lib/pdf_ex/editor.ex`
- Test: `test/pdf_ex/editor_test.exs` (append a describe block)

- [ ] **Step 1: Write the failing test**

Append inside `PdfEx.EditorTest`:

```elixir
  describe "insert_page/3" do
    # Stage a brand-new page object in dirty_objects, then insert its ref.
    defp stage_new_page(doc, width) do
      new_id = doc.trailer[:Size]

      page = %{Type: :Page, MediaBox: [0, 0, width, 792], Resources: %{}}
      doc = %{doc | dirty_objects: Map.put(doc.dirty_objects, {new_id, 0}, {:update, page})}
      {doc, {new_id, 0}}
    end

    test "insert at front: count 4, order correct, /Parent set" do
      {:ok, doc} = PdfEx.open(PdfFixtures.flat_three_page())
      {doc, page_ref} = stage_new_page(doc, 104)

      {:ok, doc2} = Editor.insert_page(doc, 1, page_ref)
      {:ok, reopened} = PdfEx.open(Serializer.serialize(doc2, []))

      assert {:ok, 4} = PdfEx.page_count(reopened)
      assert PdfFixtures.page_widths(reopened) == [104, 101, 102, 103]

      {:ok, new_page} = Resolver.resolve(reopened, page_ref)
      assert new_page[:Parent] == %PdfEx.COS.Reference{id: 2, gen: 0}
    end

    test "append at count+1" do
      {:ok, doc} = PdfEx.open(PdfFixtures.flat_three_page())
      {doc, page_ref} = stage_new_page(doc, 104)

      {:ok, doc2} = Editor.insert_page(doc, 4, page_ref)
      {:ok, reopened} = PdfEx.open(Serializer.serialize(doc2, []))
      assert PdfFixtures.page_widths(reopened) == [101, 102, 103, 104]
    end

    test "nested tree: insertion before page 1 updates inner and root /Count" do
      {:ok, doc} = PdfEx.open(PdfFixtures.nested_three_page())
      {doc, page_ref} = stage_new_page(doc, 104)

      {:ok, doc2} = Editor.insert_page(doc, 1, page_ref)
      {:ok, reopened} = PdfEx.open(Serializer.serialize(doc2, []))

      {:ok, inner} = Resolver.resolve(reopened, {3, 0})
      {:ok, root} = Resolver.resolve(reopened, {2, 0})
      assert inner[:Count] == 3
      assert root[:Count] == 4
      assert PdfFixtures.page_widths(reopened) == [104, 101, 102, 103]
    end

    test "index out of range errors" do
      {:ok, doc} = PdfEx.open(PdfFixtures.flat_three_page())
      {doc, page_ref} = stage_new_page(doc, 104)

      assert {:error, %PdfEx.Error{reason: :page_index_out_of_range}} =
               Editor.insert_page(doc, 6, page_ref)
    end

    test "ref that is not a /Page errors" do
      {:ok, doc} = PdfEx.open(PdfFixtures.flat_three_page())

      assert {:error, %PdfEx.Error{reason: :not_a_page}} =
               Editor.insert_page(doc, 1, {2, 0})
    end
  end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `mix test test/pdf_ex/editor_test.exs`
Expected: FAIL — `insert_page/3` undefined.

- [ ] **Step 3: Write minimal implementation**

Add to `lib/pdf_ex/editor.ex` (public function after `delete_page`, helpers in the private section):

```elixir
  @spec insert_page(Document.t(), pos_integer(), Document.ref_key()) ::
          {:ok, Document.t()} | {:error, Error.t()}
  def insert_page(%Document{} = doc, at, {_id, _gen} = page_ref)
      when is_integer(at) and at >= 1 do
    with {:ok, entries} <- walk(doc),
         :ok <- insert_in_range(at, length(entries)),
         {:ok, page_dict} <- fetch_page(doc, page_ref) do
      {parent_ref, higher, place} = insertion_point(doc, entries, at)

      {:ok, parent} = Resolver.resolve(doc, parent_ref)
      old_kids = parent[:Kids] || []
      new_kids = place.(old_kids, to_reference(page_ref))

      new_parent =
        parent
        |> Map.put(:Kids, new_kids)
        |> Map.put(:Count, count_of(parent, old_kids) + 1)

      new_page = Map.put(page_dict, :Parent, to_reference(parent_ref))

      dirty =
        doc.dirty_objects
        |> Map.put(parent_ref, {:update, new_parent})
        |> bump_counts(doc, higher, +1)
        |> Map.put(page_ref, {:update, new_page})

      {:ok, %{doc | dirty_objects: dirty}}
    end
  end

  def insert_page(%Document{}, _at, _ref), do: {:error, Error.new(:page_index_out_of_range)}
```

Private helpers:

```elixir
  defp insert_in_range(at, count) when at <= count + 1, do: :ok
  defp insert_in_range(_, _), do: {:error, Error.new(:page_index_out_of_range)}

  defp fetch_page(doc, ref) do
    case Resolver.resolve(doc, ref) do
      {:ok, dict} when is_map(dict) and not is_struct(dict) ->
        if dict[:Type] == :Page,
          do: {:ok, dict},
          else: {:error, Error.new(:not_a_page)}

      _ ->
        {:error, Error.new(:not_a_page)}
    end
  end

  # Empty tree: append to the root /Pages node. Otherwise insert relative to
  # the page currently at `at` (before it), or after the last page on append.
  defp insertion_point(doc, [], _at) do
    {:ok, root_ref} = PageTree.root_pages_ref(doc)
    {root_ref, [], fn kids, ref -> kids ++ [ref] end}
  end

  defp insertion_point(_doc, entries, at) when at <= length(entries) do
    %{ref: target, ancestors: [parent | higher]} = Enum.at(entries, at - 1)
    {parent, higher, fn kids, ref -> insert_relative(kids, target, ref, 0) end}
  end

  defp insertion_point(_doc, entries, _at) do
    %{ref: target, ancestors: [parent | higher]} = List.last(entries)
    {parent, higher, fn kids, ref -> insert_relative(kids, target, ref, 1) end}
  end

  defp insert_relative(kids, target_key, new_ref, shift) do
    case Enum.find_index(kids, &same_ref?(&1, target_key)) do
      nil -> kids ++ [new_ref]
      i -> List.insert_at(kids, i + shift, new_ref)
    end
  end

  defp to_reference({id, gen}), do: %Reference{id: id, gen: gen}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `mix test test/pdf_ex/editor_test.exs && mix test`
Expected: PASS; full suite green.

- [ ] **Step 5: Commit**

```bash
git add lib/pdf_ex/editor.ex test/pdf_ex/editor_test.exs
git commit -m "feat(editor): insert_page/3 with /Parent wiring and ancestor /Count maintenance"
```

---

### Task 5: Editor.reorder_pages/2

**Files:**
- Modify: `lib/pdf_ex/editor.ex`
- Test: `test/pdf_ex/editor_test.exs` (append a describe block)

- [ ] **Step 1: Write the failing test**

Append inside `PdfEx.EditorTest`:

```elixir
  describe "reorder_pages/2" do
    test "flat permutation rewrites only the root /Kids; /Count unchanged" do
      bytes = PdfFixtures.flat_three_page()
      {:ok, doc} = PdfEx.open(bytes)

      {:ok, doc2} = Editor.reorder_pages(doc, [3, 1, 2])

      # Minimal dirt: just the root /Pages node.
      assert Map.keys(doc2.dirty_objects) == [{2, 0}]

      out = Serializer.serialize(doc2, [])
      assert binary_part(out, 0, byte_size(bytes)) == bytes

      {:ok, reopened} = PdfEx.open(out)
      assert PdfFixtures.page_widths(reopened) == [103, 101, 102]
      {:ok, root} = Resolver.resolve(reopened, {2, 0})
      assert root[:Count] == 3
    end

    test "nested tree flattens under root; intermediates freed; /Parent rewired" do
      {:ok, doc} = PdfEx.open(PdfFixtures.nested_three_page())

      {:ok, doc2} = Editor.reorder_pages(doc, [3, 2, 1])
      {:ok, reopened} = PdfEx.open(Serializer.serialize(doc2, []))

      assert PdfFixtures.page_widths(reopened) == [103, 102, 101]
      assert {:ok, 3} = PdfEx.page_count(reopened)

      # Inner /Pages node (3) was freed in the new revision.
      assert reopened.xref_map[{3, 1}] == :free

      {:ok, page4} = Resolver.resolve(reopened, {4, 0})
      assert page4[:Parent] == %PdfEx.COS.Reference{id: 2, gen: 0}
    end

    test "invalid permutation errors" do
      {:ok, doc} = PdfEx.open(PdfFixtures.flat_three_page())

      assert {:error, %PdfEx.Error{reason: :invalid_permutation}} =
               Editor.reorder_pages(doc, [1, 1, 2])

      assert {:error, %PdfEx.Error{reason: :invalid_permutation}} =
               Editor.reorder_pages(doc, [1, 2])
    end
  end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `mix test test/pdf_ex/editor_test.exs`
Expected: FAIL — `reorder_pages/2` undefined.

- [ ] **Step 3: Write minimal implementation**

Add to `lib/pdf_ex/editor.ex`:

```elixir
  @doc """
  Reorders pages by a permutation of 1..page_count.

  Flat trees (all pages direct kids of the root /Pages node) get a minimal
  rewrite of the root /Kids only. Nested trees are flattened under the root:
  intermediate /Pages nodes are freed and every page's /Parent is rewired.
  Limitation: pages relying on attributes inherited from a freed intermediate
  node lose them (documented Phase 2 limitation).
  """
  @spec reorder_pages(Document.t(), [pos_integer()]) ::
          {:ok, Document.t()} | {:error, Error.t()}
  def reorder_pages(%Document{} = doc, permutation) when is_list(permutation) do
    with {:ok, entries} <- walk(doc),
         :ok <- valid_permutation(permutation, length(entries)),
         {:ok, root_ref} <- root(doc) do
      ordered_refs = Enum.map(permutation, fn i -> Enum.at(entries, i - 1).ref end)
      {:ok, root_node} = Resolver.resolve(doc, root_ref)

      dirty =
        if Enum.all?(entries, &(&1.ancestors == [root_ref])) do
          new_root = Map.put(root_node, :Kids, Enum.map(ordered_refs, &to_reference/1))
          Map.put(doc.dirty_objects, root_ref, {:update, new_root})
        else
          flatten_under_root(doc, root_node, root_ref, entries, ordered_refs)
        end

      {:ok, %{doc | dirty_objects: dirty}}
    end
  end

  def reorder_pages(%Document{}, _), do: {:error, Error.new(:invalid_permutation)}
```

Private helpers:

```elixir
  defp root(doc) do
    case PageTree.root_pages_ref(doc) do
      {:ok, ref} -> {:ok, ref}
      {:error, reason} -> {:error, Error.new(reason)}
    end
  end

  defp valid_permutation(perm, count) do
    if Enum.sort(perm) == Enum.to_list(1..count),
      do: :ok,
      else: {:error, Error.new(:invalid_permutation)}
  end

  defp flatten_under_root(doc, root_node, root_ref, entries, ordered_refs) do
    new_root =
      root_node
      |> Map.put(:Kids, Enum.map(ordered_refs, &to_reference/1))
      |> Map.put(:Count, length(ordered_refs))

    intermediates =
      entries
      |> Enum.flat_map(& &1.ancestors)
      |> Enum.uniq()
      |> Enum.reject(&(&1 == root_ref))

    base = Map.put(doc.dirty_objects, root_ref, {:update, new_root})
    base = Enum.reduce(intermediates, base, &Map.put(&2, &1, :free))

    Enum.reduce(entries, base, fn %{ref: ref}, acc ->
      {:ok, page} = Resolver.resolve(doc, ref)
      Map.put(acc, ref, {:update, Map.put(page, :Parent, to_reference(root_ref))})
    end)
  end
```

- [ ] **Step 4: Run test to verify it passes**

Run: `mix test test/pdf_ex/editor_test.exs && mix test`
Expected: PASS; full suite green.

- [ ] **Step 5: Commit**

```bash
git add lib/pdf_ex/editor.ex test/pdf_ex/editor_test.exs
git commit -m "feat(editor): reorder_pages/2 (minimal flat rewrite; nested flatten + free)"
```

---

### Task 6: Final gates

- [ ] **Step 1: Run the full quality gate**

Run: `mix format --check-formatted && mix compile --warnings-as-errors && mix test`
Expected: all green. If format fails, run `mix format` and re-check.

- [ ] **Step 2: Dialyzer**

Run: `mix dialyzer`
Expected: no NEW warnings (3 pre-existing defensive-dead-code warnings in `pdf_ex.ex:40`, `interpreter.ex:48`, `walker.ex:67` are accepted).

- [ ] **Step 3: Commit any fixes**

```bash
git add -A && git commit -m "chore(editor): phase-2 gates green" --allow-empty
```

---

## Self-review notes (author)

- **Spec coverage:** delete (Task 3, incl. lossless `:free` + prefix + free xref entry), insert (Task 4, incl. order + count), reorder (Task 5, incl. `/Count` unchanged), ancestor `/Count` on nested trees (Tasks 3 & 4 nested tests), round-trip preservation of non-page objects (Task 3 stream test), gates (Task 6). Helpers extend `PdfEx.PageTree` as the spec suggests.
- **Resolver overlay (Task 1)** is the enabler for composable edits and dirty-set assertions; it also implements the parent spec's "hot reads reflect edits" stance. No existing test resolves a dirtied ref, so it is non-breaking.
- **Type consistency:** `walk_refs` entries are `%{ref: ref_key, ancestors: [ref_key]}` (nearest-first) in Tasks 2–5; `dirty_objects` values stay `{:update, map} | :free`; all Editor returns are `{:ok, Document.t()} | {:error, %Error{}}`.
- **Known gen-bump semantics:** freed object `{id, 0}` appears as `{id, 1} => :free` in the re-opened xref map (classic table writes gen+1); tests assert accordingly.
- **Out of scope (correct):** content-stream editing, page-construction API, inherited-attribute materialization on flatten (documented limitation), UIDs/HTML (Phase 3).
