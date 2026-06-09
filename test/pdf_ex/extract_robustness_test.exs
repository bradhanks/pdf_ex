defmodule PdfEx.ExtractRobustnessTest do
  use ExUnit.Case, async: true
  alias PdfEx.Support.PdfBuilder
  alias PdfEx.Content.Interpreter
  alias PdfEx.Glyphs

  # Real-world PDFs often store /Resources (and /Font) as indirect references
  # rather than inline dicts. Found by the corpus sweep.
  test "extract_text handles /Resources stored as an indirect reference" do
    bytes =
      PdfBuilder.new()
      |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
      |> PdfBuilder.add_object("<< /Type /Pages /Count 1 /Kids [3 0 R] >>")
      |> PdfBuilder.add_object(
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] " <>
          "/Resources 6 0 R /Contents 4 0 R >>"
      )
      |> PdfBuilder.add_stream_object("BT /F1 12 Tf 10 20 Td (Hi) Tj ET")
      |> PdfBuilder.add_object("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
      |> PdfBuilder.add_object("<< /Font 7 0 R >>")
      |> PdfBuilder.add_object("<< /F1 5 0 R >>")
      |> PdfBuilder.build()

    {:ok, doc} = PdfEx.open(bytes)
    assert {:ok, text} = PdfEx.extract_text(doc)
    assert text =~ "Hi"

    # The glyph projection must survive the same shape.
    assert {:ok, indexed} = Glyphs.index(doc)
    assert [%{char: "H"}, %{char: "i"}] = indexed.glyphs[{3, 0}]
  end

  # Fonts without ToUnicode can decode to raw non-UTF8 bytes. Found by the
  # corpus sweep: String.to_charlist raised on <<243>>.
  test "glyph emission tolerates non-UTF8 decoded text" do
    {:ok, doc} =
      PdfBuilder.new()
      |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
      |> PdfBuilder.add_object("<< /Type /Pages /Count 0 /Kids [] >>")
      |> PdfBuilder.build()
      |> PdfEx.open()

    content = "BT 10 20 Td (\xF3\x41) Tj ET"
    %{glyphs: glyphs} = Interpreter.interpret_with_glyphs(content, doc, %{})

    assert [g1, g2] = glyphs
    assert g1.char_code == 0xF3
    assert g2.char_code == ?A
  end
end
