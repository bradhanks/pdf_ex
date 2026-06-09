defmodule PdfEx.Support.PdfFixtures do
  @moduledoc """
  Multi-page PDF fixtures for editor tests. Pages are distinguishable by
  MediaBox width: page N in document order has width 100 + N.
  """

  alias PdfEx.Support.PdfBuilder

  @doc """
  Flat tree: catalog(1) -> pages(2) -> [page(3) page(4) page(5)], widths
  101/102/103. Page 5 carries content stream object 6 ("BT ET") so byte
  preservation of non-page-tree objects can be asserted.
  """
  def flat_three_page do
    PdfBuilder.new()
    |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
    |> PdfBuilder.add_object("<< /Type /Pages /Count 3 /Kids [3 0 R 4 0 R 5 0 R] >>")
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 101 792] /Resources << >> >>"
    )
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 102 792] /Resources << >> >>"
    )
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 103 792] /Resources << >> /Contents 6 0 R >>"
    )
    |> PdfBuilder.add_stream_object("BT ET")
    |> PdfBuilder.build()
  end

  @doc """
  Nested two-level tree:
  catalog(1) -> root pages(2, Count 3) -> [inner pages(3, Count 2) -> [page(4) page(5)], page(6)]
  Document order: 4, 5, 6 with widths 101/102/103.
  """
  def nested_three_page do
    PdfBuilder.new()
    |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
    |> PdfBuilder.add_object("<< /Type /Pages /Count 3 /Kids [3 0 R 6 0 R] >>")
    |> PdfBuilder.add_object("<< /Type /Pages /Parent 2 0 R /Count 2 /Kids [4 0 R 5 0 R] >>")
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 3 0 R /MediaBox [0 0 101 792] /Resources << >> >>"
    )
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 3 0 R /MediaBox [0 0 102 792] /Resources << >> >>"
    )
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 103 792] /Resources << >> >>"
    )
    |> PdfBuilder.build()
  end

  @doc "Single-page doc for the cannot-delete-last-page guard."
  def one_page do
    PdfBuilder.new()
    |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
    |> PdfBuilder.add_object("<< /Type /Pages /Count 1 /Kids [3 0 R] >>")
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 101 792] /Resources << >> >>"
    )
    |> PdfBuilder.build()
  end

  @doc "Ordered MediaBox widths of a doc — the page-order fingerprint."
  def page_widths(doc) do
    {:ok, pages} = PdfEx.pages(doc)
    Enum.map(pages, fn p -> Enum.at(p.mediabox, 2) end)
  end

  @doc """
  One page, two single-glyph spans with independent positioning:
  "A" at (10, 20) via Td, "B" at (40, 20) via absolute Tm. Font F1 is a
  plain Type1 with no ToUnicode, so bytes decode as themselves.
  Objects: catalog(1), pages(2), page(3), contents(4), font(5).
  """
  def glyph_page do
    PdfBuilder.new()
    |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
    |> PdfBuilder.add_object("<< /Type /Pages /Count 1 /Kids [3 0 R] >>")
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] " <>
        "/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>"
    )
    |> PdfBuilder.add_stream_object("BT /F1 12 Tf 10 20 Td (A) Tj 1 0 0 1 40 20 Tm (B) Tj ET")
    |> PdfBuilder.add_object("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
    |> PdfBuilder.build()
  end

  @doc "Two glyph pages (same content layout) for UID-stability-under-edit tests."
  def two_glyph_pages do
    PdfBuilder.new()
    |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
    |> PdfBuilder.add_object("<< /Type /Pages /Count 2 /Kids [3 0 R 4 0 R] >>")
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] " <>
        "/Resources << /Font << /F1 7 0 R >> >> /Contents 5 0 R >>"
    )
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] " <>
        "/Resources << /Font << /F1 7 0 R >> >> /Contents 6 0 R >>"
    )
    |> PdfBuilder.add_stream_object("BT /F1 12 Tf 10 700 Td (One) Tj ET")
    |> PdfBuilder.add_stream_object("BT /F1 12 Tf 10 700 Td (Two) Tj ET")
    |> PdfBuilder.add_object("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
    |> PdfBuilder.build()
  end
end
