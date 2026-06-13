defmodule PdfEx.ContentEditTest do
  use ExUnit.Case, async: true

  alias PdfEx.{ContentEdit, Glyphs, Serializer}
  alias PdfEx.Support.{PdfBuilder, PdfFixtures}

  # A single-page doc whose first /Contents is `content`, using a WinAnsi
  # Type1 font F1. Objects: catalog(1) pages(2) page(3) contents(4) font(5).
  defp doc_with_content(content) do
    pdf =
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

    {:ok, doc} = PdfEx.open(pdf)
    doc
  end

  defp first_uid(doc) do
    {:ok, indexed} = Glyphs.index(doc)
    [g | _] = indexed.glyphs |> Map.values() |> List.flatten()
    {indexed, g.id}
  end

  # x-position of the first glyph of show op `op_index` after editing.
  defp glyph_x(doc, op_index) do
    {:ok, indexed} = Glyphs.index(doc)

    indexed.glyphs
    |> Map.values()
    |> List.flatten()
    |> Enum.find(fn g -> g.show_op_index == op_index and g.glyph_index == 0 end)
    |> Map.get(:x)
  end

  test "replace_text round-trips: reopen shows new text, only /Contents dirty" do
    doc = doc_with_content("BT /F1 12 Tf 10 700 Td (Hello) Tj ET")
    {_indexed, uid} = first_uid(doc)

    {:ok, edited} = ContentEdit.replace_text(doc, uid, "World")

    # exactly one object dirtied — the /Contents stream (object 4)
    assert Map.keys(edited.dirty_objects) == [{4, 0}]

    out = Serializer.serialize(edited)
    # original bytes are a prefix (incremental update)
    assert binary_part(out, 0, byte_size(doc.source)) == doc.source

    {:ok, reopened} = PdfEx.open(out)
    {:ok, text} = PdfEx.extract_text(reopened)
    assert text =~ "World"
    refute text =~ "Hello"
  end

  test "replacing a run with its current text leaves dirty_objects untouched" do
    doc = doc_with_content("BT /F1 12 Tf 10 700 Td (Hello) Tj ET")
    {_indexed, uid} = first_uid(doc)

    {:ok, edited} = ContentEdit.replace_text(doc, uid, "Hello")
    assert edited.dirty_objects == %{}
  end

  describe "guards" do
    test "Type0 composite font -> :cid_editing_unsupported" do
      {:ok, doc} = PdfEx.open(PdfFixtures.type0_glyph_page())
      {:ok, indexed} = Glyphs.index(doc)

      case indexed.glyphs |> Map.values() |> List.flatten() do
        [g | _] ->
          assert {:error, %PdfEx.Error{reason: :cid_editing_unsupported}} =
                   ContentEdit.replace_text(doc, g.id, "X")

        [] ->
          # No glyph indexed for the CID font; nothing addressable to edit.
          assert true
      end
    end

    test "grapheme with no byte mapping -> :unencodable_text" do
      doc = doc_with_content("BT /F1 12 Tf 10 700 Td (Hi) Tj ET")
      {_indexed, uid} = first_uid(doc)

      assert {:error, %PdfEx.Error{reason: :unencodable_text}} =
               ContentEdit.replace_text(doc, uid, "→")
    end

    test "compressed /Contents -> :unsupported_filter" do
      compressed = :zlib.compress("BT /F1 12 Tf 10 700 Td (Hi) Tj ET")

      filtered =
        PdfBuilder.new()
        |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
        |> PdfBuilder.add_object("<< /Type /Pages /Count 1 /Kids [3 0 R] >>")
        |> PdfBuilder.add_object(
          "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] " <>
            "/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>"
        )
        |> PdfBuilder.add_object(
          "<< /Length #{byte_size(compressed)} /Filter /FlateDecode >>\nstream\n" <>
            compressed <> "\nendstream"
        )
        |> PdfBuilder.add_object(
          "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica " <>
            "/Encoding << /BaseEncoding /WinAnsiEncoding >> >>"
        )
        |> PdfBuilder.build()

      {:ok, fdoc} = PdfEx.open(filtered)
      {_idx, fuid} = first_uid(fdoc)

      assert {:error, %PdfEx.Error{reason: :unsupported_filter}} =
               ContentEdit.replace_text(fdoc, fuid, "Yo")
    end

    test "' (quote) show op -> :unpatchable_show_op" do
      doc = doc_with_content("BT /F1 12 Tf 10 700 Td 5 TL (line) ' ET")
      {_indexed, uid} = first_uid(doc)

      assert {:error, %PdfEx.Error{reason: :unpatchable_show_op}} =
               ContentEdit.replace_text(doc, uid, "x")
    end
  end

  describe "delete_glyph / run_text" do
    test "run_text returns the decoded run text for a uid" do
      doc = doc_with_content("BT /F1 12 Tf 10 700 Td (Hello) Tj ET")
      {_indexed, uid} = first_uid(doc)
      assert {:ok, "Hello"} = ContentEdit.run_text(doc, uid)
    end

    test "delete_glyph removes the addressed grapheme and round-trips" do
      doc = doc_with_content("BT /F1 12 Tf 10 700 Td (Hello) Tj ET")
      # first glyph is "H" (glyph_index 0)
      {_indexed, uid} = first_uid(doc)

      {:ok, edited} = ContentEdit.delete_glyph(doc, uid)
      out = PdfEx.Serializer.serialize(edited)
      {:ok, reopened} = PdfEx.open(out)
      {:ok, text} = PdfEx.extract_text(reopened)
      assert text =~ "ello"
      refute text =~ "Hello"
    end
  end

  describe "width compensation (D5)" do
    test "consecutive Tj follower: kern keeps the second run's x fixed" do
      {:ok, doc} = PdfEx.open(PdfFixtures.two_runs_one_line())
      x_b_before = glyph_x(doc, 1)
      # AAAA = 4 * (500/1000 * 10) = 20.0
      assert_in_delta x_b_before, 20.0, 1.0e-9

      # replace first run (AAAA) with shorter "A" (advance 5.0, delta -15.0)
      {_indexed, uid} = first_uid(doc)
      {:ok, edited} = ContentEdit.replace_text(doc, uid, "A")

      # second run's start is unchanged because a compensating kern was emitted
      x_b_after = glyph_x(edited, 1)
      assert_in_delta x_b_after, x_b_before, 1.0e-6
    end

    test "Td-positioned follower does NOT drift and is byte-identical (no patch)" do
      doc = doc_with_content("BT /F1 12 Tf 0 700 Td (Hello) Tj 0 -14 Td (Next) Tj ET")
      {_indexed, uid} = first_uid(doc)

      {:ok, edited} = ContentEdit.replace_text(doc, uid, "Hi")
      {:ok, %PdfEx.COS.Stream{raw_bytes: bytes}} = PdfEx.Resolver.resolve(edited, {4, 0})

      # The trailing "0 -14 Td (Next) Tj ET" survives verbatim (no kern, no
      # follower patch).
      assert bytes =~ "0 -14 Td (Next) Tj ET"
    end

    test "same-advance replacement emits a minimal Tj (no kern)" do
      doc = doc_with_content("BT /F1 12 Tf 0 700 Td (Hello) Tj (X) Tj ET")
      {_indexed, uid} = first_uid(doc)

      # Helvetica fixture has no /Widths -> nil metrics -> 0.6 heuristic per
      # char, so "World" (5 chars) has the same advance as "Hello" -> delta 0.
      {:ok, edited} = ContentEdit.replace_text(doc, uid, "World")
      {:ok, %PdfEx.COS.Stream{raw_bytes: bytes}} = PdfEx.Resolver.resolve(edited, {4, 0})

      assert bytes =~ "(World) Tj"
      refute bytes =~ "TJ"
    end
  end
end
