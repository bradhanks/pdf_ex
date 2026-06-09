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
