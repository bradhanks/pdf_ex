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
