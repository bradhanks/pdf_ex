defmodule PdfEx.XRef.WalkerTest do
  use ExUnit.Case, async: true
  alias PdfEx.Support.{PdfBuilder, PdfFixtures}
  alias PdfEx.{Resolver, Serializer}

  test "hybrid-reference file: /XRefStm is followed so compressed-only objects resolve" do
    {:ok, doc} = PdfEx.open(PdfFixtures.hybrid_xref_stm_pdf())

    # Object 5 is marked free in the classic table and exists ONLY via the
    # compressed xref stream pointed to by /XRefStm.
    assert {:ok, %{Count: 42}} = Resolver.resolve(doc, {5, 0})
    assert {:ok, 1} = PdfEx.page_count(doc)
  end

  test "an incremental update overriding an existing object id wins over the original" do
    bytes =
      PdfBuilder.new()
      |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
      |> PdfBuilder.add_object("<< /Type /Pages /Count 0 /Kids [] >>")
      |> PdfBuilder.build()

    {:ok, doc} = PdfEx.open(bytes)

    dirtied = %{
      doc
      | dirty_objects: %{{2, 0} => {:update, %{Type: :Pages, Count: 42, Kids: []}}}
    }

    out = Serializer.serialize(dirtied, [])
    {:ok, reopened} = PdfEx.open(out)

    # The newer revision's offset must shadow the original entry...
    assert {:resolved, offset} = reopened.xref_map[{2, 0}]
    assert offset >= byte_size(bytes)

    # ...so resolution sees the updated object.
    assert {:ok, %{Count: 42}} = Resolver.resolve(reopened, {2, 0})
  end
end
