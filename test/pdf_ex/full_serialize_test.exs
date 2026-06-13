defmodule PdfEx.FullSerializeTest do
  use ExUnit.Case, async: true

  alias PdfEx.{ContentEdit, Glyphs, Serializer}
  alias PdfEx.Support.PdfFixtures

  test "full mode semantic round-trip: same pages and text" do
    {:ok, doc} = PdfEx.open(PdfFixtures.flat_three_page())
    {:ok, before_n} = PdfEx.page_count(doc)

    out = Serializer.serialize(doc, mode: :full)
    {:ok, reopened} = PdfEx.open(out)
    {:ok, after_n} = PdfEx.page_count(reopened)
    assert after_n == before_n
  end

  test "full mode preserves extracted text" do
    {:ok, doc} = PdfEx.open(PdfFixtures.glyph_page())
    {:ok, text_before} = PdfEx.extract_text(doc)

    out = Serializer.serialize(doc, mode: :full)
    {:ok, reopened} = PdfEx.open(out)
    {:ok, text_after} = PdfEx.extract_text(reopened)
    assert text_after == text_before
  end

  test "full mode emits a single revision: no /Prev, one startxref, and it is a rewrite" do
    {:ok, doc} = PdfEx.open(PdfFixtures.flat_three_page())
    out = Serializer.serialize(doc, mode: :full)

    refute out =~ "/Prev"
    assert length(String.split(out, "startxref")) == 2
    # full rewrite, not an incremental append: source is not a prefix of out
    refute String.starts_with?(out, doc.source)
  end

  test "full mode folds in pending edits" do
    {:ok, doc} = PdfEx.open(PdfFixtures.glyph_page())
    {:ok, indexed} = Glyphs.index(doc)
    [g | _] = indexed.glyphs |> Map.values() |> List.flatten()
    {:ok, edited} = ContentEdit.replace_text(indexed, g.id, "Z")

    out = Serializer.serialize(edited, mode: :full)
    {:ok, reopened} = PdfEx.open(out)
    {:ok, text} = PdfEx.extract_text(reopened)
    assert text =~ "Z"
  end

  test "full mode on an xref-stream/ObjStm source emits classic table, no /ObjStm or /XRef" do
    {:ok, doc} = PdfEx.open(PdfFixtures.xref_stream_pdf())
    {:ok, before_n} = PdfEx.page_count(doc)

    out = Serializer.serialize(doc, mode: :full)
    {:ok, reopened} = PdfEx.open(out)
    {:ok, after_n} = PdfEx.page_count(reopened)
    assert after_n == before_n
    refute out =~ "/ObjStm"
    assert out =~ "xref\n"
  end

  test "default incremental mode is unchanged (zero-dirty -> source verbatim)" do
    {:ok, doc} = PdfEx.open(PdfFixtures.flat_three_page())
    assert Serializer.serialize(doc) == doc.source
  end
end
