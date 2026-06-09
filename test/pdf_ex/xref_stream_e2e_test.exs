defmodule PdfEx.XrefStreamE2eTest do
  use ExUnit.Case, async: true
  alias PdfEx.Support.PdfFixtures
  alias PdfEx.{Resolver, Serializer}

  test "opens a PDF 1.5 xref-stream document" do
    {:ok, doc} = PdfEx.open(PdfFixtures.xref_stream_pdf())

    assert doc.xref_style == :stream
    assert {:ok, 1} = PdfEx.page_count(doc)
    assert {:ok, %{Type: :Catalog}} = Resolver.resolve(doc, {1, 0})
  end

  test "incremental update appends an xref STREAM section (fix D, end-to-end)" do
    bytes = PdfFixtures.xref_stream_pdf()
    {:ok, doc} = PdfEx.open(bytes)

    new_id = doc.trailer[:Size]
    dirtied = %{doc | dirty_objects: %{{new_id, 0} => {:update, %{Type: :PdfExTest, Value: 7}}}}

    out = Serializer.serialize(dirtied, [])
    assert binary_part(out, 0, byte_size(bytes)) == bytes

    # The appended revision must use the source's native xref style.
    appended = binary_part(out, byte_size(bytes), byte_size(out) - byte_size(bytes))
    assert appended =~ "/Type /XRef"
    refute appended =~ "trailer"

    {:ok, reopened} = PdfEx.open(out)
    assert reopened.xref_style == :stream
    assert {:ok, %{Value: 7}} = Resolver.resolve(reopened, {new_id, 0})
    assert {:ok, %{Type: :Catalog}} = Resolver.resolve(reopened, {1, 0})
  end
end
