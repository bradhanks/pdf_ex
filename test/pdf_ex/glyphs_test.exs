defmodule PdfEx.GlyphsTest do
  use ExUnit.Case, async: true
  alias PdfEx.Support.PdfFixtures
  alias PdfEx.{Glyphs, Editor, Serializer}

  test "index/1 assigns page-object-id UIDs and a uid_index" do
    {:ok, doc} = PdfEx.open(PdfFixtures.glyph_page())
    {:ok, doc} = Glyphs.index(doc)

    # Page object is id 3; two glyphs on it.
    assert [%{id: "p_3_g_0", char: "A"}, %{id: "p_3_g_1", char: "B"}] = doc.glyphs[{3, 0}]

    assert doc.uid_index["p_3_g_0"] == {:glyph, {4, 0}, 0, 0}
    assert doc.uid_index["p_3_g_1"] == {:glyph, {4, 0}, 1, 0}
  end

  test "UID stability: two parses produce identical uid_index keys" do
    bytes = PdfFixtures.glyph_page()
    {:ok, d1} = PdfEx.open(bytes)
    {:ok, d1} = Glyphs.index(d1)
    {:ok, d2} = PdfEx.open(bytes)
    {:ok, d2} = Glyphs.index(d2)

    assert Map.keys(d1.uid_index) |> Enum.sort() == Map.keys(d2.uid_index) |> Enum.sort()
  end

  test "UID stability: deleting page 1 (Phase 2) does not renumber page 2 UIDs" do
    {:ok, doc} = PdfEx.open(PdfFixtures.two_glyph_pages())
    {:ok, doc} = Glyphs.index(doc)
    before_uids = doc.glyphs[{4, 0}] |> Enum.map(& &1.id)

    {:ok, edited} = Editor.delete_page(doc, 1)
    {:ok, reopened} = PdfEx.open(Serializer.serialize(edited, []))
    {:ok, reopened} = Glyphs.index(reopened)

    assert reopened.glyphs[{4, 0}] |> Enum.map(& &1.id) == before_uids
  end

  test "index/1 is idempotent (memoized)" do
    {:ok, doc} = PdfEx.open(PdfFixtures.glyph_page())
    {:ok, once} = Glyphs.index(doc)
    {:ok, twice} = Glyphs.index(once)
    assert once.uid_index == twice.uid_index
  end
end
