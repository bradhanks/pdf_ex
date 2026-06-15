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

  @doc """
  Nested tree where pages 4/5 INHERIT MediaBox (width 150) and Resources
  from the inner /Pages node — they carry neither themselves. Page 6 owns
  its MediaBox (width 103). Exercises inherited-attribute materialization
  when reorder flattens the tree and frees the inner node.
  """
  def nested_inherited do
    PdfBuilder.new()
    |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
    |> PdfBuilder.add_object("<< /Type /Pages /Count 3 /Kids [3 0 R 6 0 R] >>")
    |> PdfBuilder.add_object(
      "<< /Type /Pages /Parent 2 0 R /Count 2 /Kids [4 0 R 5 0 R] " <>
        "/MediaBox [0 0 150 792] /Resources << >> >>"
    )
    |> PdfBuilder.add_object("<< /Type /Page /Parent 3 0 R >>")
    |> PdfBuilder.add_object("<< /Type /Page /Parent 3 0 R >>")
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 103 792] /Resources << >> >>"
    )
    |> PdfBuilder.build()
  end

  @doc """
  A PDF 1.5 document whose cross-reference is an xref STREAM (no classic
  table): catalog(1), pages(2), page(3), xref stream object(4).
  Exercises the :stream xref style end-to-end.
  """
  def xref_stream_pdf(payload_form \\ :compressed)

  def xref_stream_pdf(payload_form) do
    header = "%PDF-1.5\n%\xFF\xFF\xFF\xFF\n"

    objects = [
      {1, "<< /Type /Catalog /Pages 2 0 R >>"},
      {2, "<< /Type /Pages /Count 1 /Kids [3 0 R] >>"},
      {3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << >> >>"}
    ]

    {body, offsets} =
      Enum.reduce(objects, {<<>>, %{}}, fn {id, data}, {bin, off} ->
        offset = byte_size(header) + byte_size(bin)
        {bin <> "#{id} 0 obj\n#{data}\nendobj\n", Map.put(off, id, offset)}
      end)

    xref_offset = byte_size(header) + byte_size(body)

    payload =
      <<0, 0::32, 65535::16>> <>
        <<1, offsets[1]::32, 0::16>> <>
        <<1, offsets[2]::32, 0::16>> <>
        <<1, offsets[3]::32, 0::16>> <>
        <<1, xref_offset::32, 0::16>>

    {stream_bytes, filter_entry} =
      case payload_form do
        :compressed -> {:zlib.compress(payload), "/Filter /FlateDecode "}
        :uncompressed -> {payload, ""}
      end

    dict =
      "<< /Type /XRef /Size 5 /W [1 4 2] /Index [0 5] " <>
        filter_entry <> "/Length #{byte_size(stream_bytes)} /Root 1 0 R >>"

    xref_obj = "4 0 obj\n#{dict}\nstream\n#{stream_bytes}\nendstream\nendobj\n"

    header <> body <> xref_obj <> "startxref\n#{xref_offset}\n%%EOF\n"
  end

  @doc """
  A hybrid-reference PDF (ISO 32000 §7.5.8.4): a classic xref TABLE that old
  readers use (where object 5 is marked free), plus a `/XRefStm` in the classic
  trailer pointing at a compressed xref STREAM that holds object 5's real
  (type-2, compressed-in-ObjStm) entry. Object 5 is resolvable ONLY by following
  `/XRefStm`. Catalog references it via `/Special`.
  """
  def hybrid_xref_stm_pdf do
    header = "%PDF-1.5\n%\xFF\xFF\xFF\xFF\n"

    obj1 = "1 0 obj\n<< /Type /Catalog /Pages 2 0 R /Special 5 0 R >>\nendobj\n"
    obj2 = "2 0 obj\n<< /Type /Pages /Count 1 /Kids [3 0 R] >>\nendobj\n"

    obj3 =
      "3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << >> >>\nendobj\n"

    # ObjStm holding object 5 at relative offset 0; /First = byte_size("5 0\n").
    objstm = "5 0\n<< /Count 42 >>"

    obj4 =
      "4 0 obj\n<< /Type /ObjStm /N 1 /First 4 /Length #{byte_size(objstm)} >>\n" <>
        "stream\n#{objstm}\nendstream\nendobj\n"

    # xref stream: object 5 is type-2 (compressed in ObjStm 4, index 0).
    payload = <<2, 4::32, 0::16>>
    compressed = :zlib.compress(payload)

    xref_dict =
      "<< /Type /XRef /Size 7 /W [1 4 2] /Index [5 1] /Root 1 0 R " <>
        "/Filter /FlateDecode /Length #{byte_size(compressed)} >>"

    off1 = byte_size(header)
    off2 = off1 + byte_size(obj1)
    off3 = off2 + byte_size(obj2)
    off4 = off3 + byte_size(obj3)
    stm_off = off4 + byte_size(obj4)

    obj6 = "6 0 obj\n#{xref_dict}\nstream\n#{compressed}\nendstream\nendobj\n"
    classic_off = stm_off + byte_size(obj6)

    entry = fn off, gen, type ->
      "#{String.pad_leading("#{off}", 10, "0")} #{String.pad_leading("#{gen}", 5, "0")} #{type} \n"
    end

    table =
      "xref\n0 7\n" <>
        entry.(0, 65535, "f") <>
        entry.(off1, 0, "n") <>
        entry.(off2, 0, "n") <>
        entry.(off3, 0, "n") <>
        entry.(off4, 0, "n") <>
        entry.(0, 0, "f") <>
        entry.(stm_off, 0, "n")

    trailer = "trailer\n<< /Size 7 /Root 1 0 R /XRefStm #{stm_off} >>\n"

    header <>
      obj1 <>
      obj2 <>
      obj3 <>
      obj4 <>
      obj6 <>
      table <>
      trailer <>
      "startxref\n#{classic_off}\n%%EOF\n"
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

  @doc """
  One page, one show op "AV" (two glyphs) with an explicit /Widths font so
  real advances differ sharply from the 0.6 heuristic. 'A' (code 65) is wide
  (900), 'V' (code 86) is narrow (100). Objects: catalog(1) pages(2) page(3)
  contents(4) font(5).
  """
  def widths_glyph_page do
    widths =
      "[" <>
        Enum.map_join(65..86, " ", fn c ->
          cond do
            c == 65 -> "900"
            c == 86 -> "100"
            true -> "500"
          end
        end) <> "]"

    PdfBuilder.new()
    |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
    |> PdfBuilder.add_object("<< /Type /Pages /Count 1 /Kids [3 0 R] >>")
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] " <>
        "/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>"
    )
    |> PdfBuilder.add_stream_object("BT /F1 10 Tf 0 700 Td (AV) Tj ET")
    |> PdfBuilder.add_object(
      "<< /Type /Font /Subtype /Type1 /BaseFont /Custom " <>
        "/FirstChar 65 /LastChar 86 /Widths #{widths} >>"
    )
    |> PdfBuilder.build()
  end

  @doc """
  One page whose font is a composite Type0 font — editing must be rejected.
  The content shows a 2-byte string. Objects: catalog(1) pages(2) page(3)
  contents(4) font(5).
  """
  def type0_glyph_page do
    PdfBuilder.new()
    |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
    |> PdfBuilder.add_object("<< /Type /Pages /Count 1 /Kids [3 0 R] >>")
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] " <>
        "/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>"
    )
    |> PdfBuilder.add_stream_object("BT /F1 12 Tf 10 700 Td <0041> Tj ET")
    |> PdfBuilder.add_object("<< /Type /Font /Subtype /Type0 /BaseFont /Custom >>")
    |> PdfBuilder.build()
  end

  @doc """
  One line, two consecutive show ops with NO positioning between them:
  `(AAAA) Tj (B) Tj`. Replacing the first run changes the second run's start
  unless a compensating kern is emitted. Uses the /Widths font so advances are
  exact (every code 500 glyph-space = 5.0 text units at size 10, except
  'B'=100). Objects: catalog(1) pages(2) page(3) contents(4) font(5).
  """
  def two_runs_one_line do
    widths =
      "[" <> Enum.map_join(65..90, " ", fn c -> if c == 66, do: "100", else: "500" end) <> "]"

    PdfBuilder.new()
    |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
    |> PdfBuilder.add_object("<< /Type /Pages /Count 1 /Kids [3 0 R] >>")
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] " <>
        "/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>"
    )
    |> PdfBuilder.add_stream_object("BT /F1 10 Tf 0 700 Td (AAAA) Tj (B) Tj ET")
    |> PdfBuilder.add_object(
      "<< /Type /Font /Subtype /Type1 /BaseFont /Custom " <>
        "/FirstChar 65 /LastChar 90 /Widths #{widths} " <>
        "/Encoding << /BaseEncoding /WinAnsiEncoding >> >>"
    )
    |> PdfBuilder.build()
  end

  @doc """
  One page: a large-font (24pt) title "Title", a body line "Body text here" at
  10pt, and a bullet line "\\267 Item one" at 10pt. Single Helvetica WinAnsi
  font. Objects: catalog(1) pages(2) page(3) contents(4) font(5).
  """
  def semantic_page do
    content =
      "BT /F1 24 Tf 50 700 Td (Title) Tj ET " <>
        "BT /F1 10 Tf 50 670 Td (Body text here) Tj ET " <>
        "BT /F1 10 Tf 50 650 Td (\\267 Item one) Tj ET"

    PdfBuilder.new()
    |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
    |> PdfBuilder.add_object("<< /Type /Pages /Count 1 /Kids [3 0 R] >>")
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] " <>
        "/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>"
    )
    |> PdfBuilder.add_stream_object(content)
    |> PdfBuilder.add_object(
      "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica " <>
        "/Encoding << /BaseEncoding /WinAnsiEncoding >> >>"
    )
    |> PdfBuilder.build()
  end

  @doc """
  One line, two runs on the same y: `(Hello) Tj (World) Tj` — rendered as one
  semantic block "Hello World" spanning two runs. Helvetica WinAnsi.
  Objects: catalog(1) pages(2) page(3) contents(4) font(5).
  """
  def two_run_line do
    PdfBuilder.new()
    |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
    |> PdfBuilder.add_object("<< /Type /Pages /Count 1 /Kids [3 0 R] >>")
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] " <>
        "/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>"
    )
    |> PdfBuilder.add_stream_object("BT /F1 10 Tf 50 700 Td (Hello) Tj 40 0 Td (World) Tj ET")
    |> PdfBuilder.add_object(
      "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica " <>
        "/Encoding << /BaseEncoding /WinAnsiEncoding >> >>"
    )
    |> PdfBuilder.build()
  end

  @doc """
  One run of five glyphs: `(ABCDE) Tj`. Helvetica WinAnsi. For delete-index
  shift tests. Objects: catalog(1) pages(2) page(3) contents(4) font(5).
  """
  def abcde_run do
    PdfBuilder.new()
    |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
    |> PdfBuilder.add_object("<< /Type /Pages /Count 1 /Kids [3 0 R] >>")
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] " <>
        "/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>"
    )
    |> PdfBuilder.add_stream_object("BT /F1 12 Tf 50 700 Td (ABCDE) Tj ET")
    |> PdfBuilder.add_object(
      "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica " <>
        "/Encoding << /BaseEncoding /WinAnsiEncoding >> >>"
    )
    |> PdfBuilder.build()
  end

  @doc """
  Type0 / Identity-H font showing CIDs 0x41 0x42 0x43 ("ABC" via ToUnicode);
  descendant /W gives CIDs 65..67 widths 500/600/700, /DW 1000.
  Objects: catalog(1) pages(2) page(3) contents(4) type0(5) cidfont(6) tounicode(7).
  """
  def identity_h_abc do
    cmap =
      "/CIDInit /ProcSet findresource begin 12 dict begin begincmap\n" <>
        "1 begincodespacerange <0000> <FFFF> endcodespacerange\n" <>
        "3 beginbfchar\n<0041> <0041>\n<0042> <0042>\n<0043> <0043>\nendbfchar\n" <>
        "endcmap CMapName currentdict /CMap defineresource pop end end"

    PdfBuilder.new()
    |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
    |> PdfBuilder.add_object("<< /Type /Pages /Count 1 /Kids [3 0 R] >>")
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] " <>
        "/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>"
    )
    |> PdfBuilder.add_stream_object("BT /F1 12 Tf 50 700 Td <004100420043> Tj ET")
    |> PdfBuilder.add_object(
      "<< /Type /Font /Subtype /Type0 /BaseFont /F /Encoding /Identity-H " <>
        "/DescendantFonts [6 0 R] /ToUnicode 7 0 R >>"
    )
    |> PdfBuilder.add_object(
      "<< /Type /Font /Subtype /CIDFontType2 /BaseFont /F " <>
        "/CIDToGIDMap /Identity /DW 1000 /W [65 [500 600 700]] >>"
    )
    |> PdfBuilder.add_stream_object(cmap)
    |> PdfBuilder.build()
  end

  @doc "Type0 font with NO /ToUnicode — editing must stay refused."
  def type0_no_tounicode do
    PdfBuilder.new()
    |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
    |> PdfBuilder.add_object("<< /Type /Pages /Count 1 /Kids [3 0 R] >>")
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] " <>
        "/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>"
    )
    |> PdfBuilder.add_stream_object("BT /F1 12 Tf 50 700 Td <0041> Tj ET")
    |> PdfBuilder.add_object(
      "<< /Type /Font /Subtype /Type0 /BaseFont /F /Encoding /Identity-H " <>
        "/DescendantFonts [6 0 R] >>"
    )
    |> PdfBuilder.add_object("<< /Type /Font /Subtype /CIDFontType2 /BaseFont /F /DW 1000 >>")
    |> PdfBuilder.build()
  end
end
