defmodule PdfEx.XRef.WalkerTest do
  use ExUnit.Case, async: true
  alias PdfEx.Support.PdfBuilder
  alias PdfEx.{Resolver, Serializer}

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
