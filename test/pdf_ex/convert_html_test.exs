defmodule PdfEx.ConvertHtmlTest do
  use ExUnit.Case, async: true
  alias PdfEx.Support.PdfFixtures
  alias PdfEx.Convert

  test "visual mode: one data-uid span per glyph with transformed coordinates" do
    {:ok, doc} = PdfEx.open(PdfFixtures.glyph_page())
    {:ok, html} = Convert.to_html(doc, mode: :visual)

    # y_html = 792 - 20 - 12 = 760
    assert html =~ ~s(data-uid="p_3_g_0")
    assert html =~ ~s(data-uid="p_3_g_1")
    assert html =~ ~r/data-uid="p_3_g_0"[^>]*left:10(\.0)?px/
    assert html =~ ~r/data-uid="p_3_g_0"[^>]*top:760(\.0)?px/
    assert html =~ ~r/data-uid="p_3_g_1"[^>]*left:40(\.0)?px/
    assert html =~ ">A</span>"
    assert html =~ ">B</span>"
  end

  test "glyph text is HTML-escaped" do
    bytes =
      PdfEx.Support.PdfBuilder.new()
      |> PdfEx.Support.PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
      |> PdfEx.Support.PdfBuilder.add_object("<< /Type /Pages /Count 1 /Kids [3 0 R] >>")
      |> PdfEx.Support.PdfBuilder.add_object(
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] " <>
          "/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>"
      )
      |> PdfEx.Support.PdfBuilder.add_stream_object("BT /F1 12 Tf 10 20 Td (<&>) Tj ET")
      |> PdfEx.Support.PdfBuilder.add_object(
        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"
      )
      |> PdfEx.Support.PdfBuilder.build()

    {:ok, doc} = PdfEx.open(bytes)
    {:ok, html} = Convert.to_html(doc, mode: :visual)

    assert html =~ ">&lt;</span>"
    assert html =~ ">&amp;</span>"
    assert html =~ ">&gt;</span>"
  end

  test "unsupported mode errors" do
    {:ok, doc} = PdfEx.open(PdfFixtures.glyph_page())

    assert {:error, %PdfEx.Error{reason: :unsupported_mode}} =
             Convert.to_html(doc, mode: :semantic)
  end
end
