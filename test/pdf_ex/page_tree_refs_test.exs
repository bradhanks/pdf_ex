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
