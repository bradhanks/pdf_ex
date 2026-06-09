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
