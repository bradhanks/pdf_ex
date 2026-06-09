defmodule PdfEx.TrailerIdTest do
  use ExUnit.Case, async: true
  alias PdfEx.Support.PdfBuilder
  alias PdfEx.Serializer

  defp id_pdf do
    PdfBuilder.new()
    |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
    |> PdfBuilder.add_object("<< /Type /Pages /Count 0 /Kids [] >>")
    |> PdfBuilder.with_trailer_extra("/ID [<AABB> <CCDD>]")
    |> PdfBuilder.build()
  end

  test "source /ID parses as two raw binaries" do
    {:ok, doc} = PdfEx.open(id_pdf())
    assert doc.trailer[:ID] == [<<0xAA, 0xBB>>, <<0xCC, 0xDD>>]
  end

  test "incremental trailer re-emits /ID as hex strings; re-parse preserves the bytes" do
    {:ok, doc} = PdfEx.open(id_pdf())

    new_id = doc.trailer[:Size]
    dirtied = %{doc | dirty_objects: %{{new_id, 0} => {:update, %{Type: :PdfExTest}}}}

    out = Serializer.serialize(dirtied, [])
    appended = binary_part(out, byte_size(doc.source), byte_size(out) - byte_size(doc.source))
    assert appended =~ "/ID [<AABB> <CCDD>]"

    {:ok, reopened} = PdfEx.open(out)
    assert reopened.trailer[:ID] == [<<0xAA, 0xBB>>, <<0xCC, 0xDD>>]
  end

  test "documents without /ID are unaffected" do
    bytes =
      PdfBuilder.new()
      |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
      |> PdfBuilder.add_object("<< /Type /Pages /Count 0 /Kids [] >>")
      |> PdfBuilder.build()

    {:ok, doc} = PdfEx.open(bytes)
    dirtied = %{doc | dirty_objects: %{{3, 0} => {:update, %{Type: :PdfExTest}}}}

    out = Serializer.serialize(dirtied, [])
    refute out =~ "/ID"
    {:ok, _reopened} = PdfEx.open(out)
  end
end
