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

    test "any edit drops memoized glyph projections (stale-UID guard)" do
      {:ok, doc} = PdfEx.open(PdfFixtures.flat_three_page())
      {:ok, indexed} = PdfEx.Glyphs.index(doc)
      assert indexed.glyphs != nil

      {:ok, edited} = Editor.delete_page(indexed, 2)
      assert edited.glyphs == nil
      assert edited.uid_index == nil
    end

    test "non-page-tree objects are byte-preserved after delete" do
      bytes = PdfFixtures.flat_three_page()
      {:ok, doc} = PdfEx.open(bytes)
      {:ok, doc2} = Editor.delete_page(doc, 2)
      {:ok, reopened} = PdfEx.open(Serializer.serialize(doc2, []))

      assert {:ok, %PdfEx.COS.Stream{raw_bytes: "BT ET"}} = Resolver.resolve(reopened, {6, 0})
    end

    test "non-integer /Count is recomputed from kids instead of raising ArithmeticError" do
      alias PdfEx.Support.PdfBuilder

      pdf =
        PdfBuilder.new()
        |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
        |> PdfBuilder.add_object("<< /Type /Pages /Count (foo) /Kids [3 0 R 4 0 R] >>")
        |> PdfBuilder.add_object("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 10 10] >>")
        |> PdfBuilder.add_object("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 10 10] >>")
        |> PdfBuilder.build()

      {:ok, doc} = PdfEx.open(pdf)
      assert {:ok, _doc2} = Editor.delete_page(doc, 1)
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

  describe "insert_page/3" do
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

    test "flatten materializes attributes inherited from freed intermediate nodes" do
      {:ok, doc} = PdfEx.open(PdfFixtures.nested_inherited())
      assert PdfFixtures.page_widths(doc) == [150, 150, 103]

      {:ok, doc2} = Editor.reorder_pages(doc, [3, 2, 1])
      {:ok, reopened} = PdfEx.open(Serializer.serialize(doc2, []))

      # Pages 4/5 inherited width 150 from the (now freed) inner node — the
      # flatten must have copied MediaBox/Resources onto the page dicts.
      assert PdfFixtures.page_widths(reopened) == [103, 150, 150]

      {:ok, page4} = Resolver.resolve(reopened, {4, 0})
      assert page4[:MediaBox] == [0, 0, 150, 792]
      assert page4[:Resources] == %{}
    end

    test "invalid permutation errors" do
      {:ok, doc} = PdfEx.open(PdfFixtures.flat_three_page())

      assert {:error, %PdfEx.Error{reason: :invalid_permutation}} =
               Editor.reorder_pages(doc, [1, 1, 2])

      assert {:error, %PdfEx.Error{reason: :invalid_permutation}} =
               Editor.reorder_pages(doc, [1, 2])
    end
  end

  # Stage a brand-new page object in dirty_objects, then insert its ref.
  defp stage_new_page(doc, width) do
    new_id = doc.trailer[:Size]

    page = %{Type: :Page, MediaBox: [0, 0, width, 792], Resources: %{}}
    doc = %{doc | dirty_objects: Map.put(doc.dirty_objects, {new_id, 0}, {:update, page})}
    {doc, {new_id, 0}}
  end
end
