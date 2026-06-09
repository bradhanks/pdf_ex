defmodule PdfEx.ConvertMutationTest do
  use ExUnit.Case, async: true
  alias PdfEx.Support.PdfFixtures
  alias PdfEx.{Convert, Glyphs, Serializer}

  defp indexed_doc do
    {:ok, doc} = PdfEx.open(PdfFixtures.glyph_page())
    {:ok, doc} = Glyphs.index(doc)
    doc
  end

  test "round-trip: move A by +5x; B and all other bytes untouched" do
    doc = indexed_doc()
    bytes = doc.source

    {:ok, doc2} = Convert.apply_visual_mutation(doc, "p_3_g_0", %{x: 15, y: 20})

    # Only the /Contents object is dirty.
    assert Map.keys(doc2.dirty_objects) == [{4, 0}]

    out = Serializer.serialize(doc2, [])
    assert binary_part(out, 0, byte_size(bytes)) == bytes

    {:ok, reopened} = PdfEx.open(out)
    {:ok, reopened} = Glyphs.index(reopened)

    [a, b] = reopened.glyphs[{3, 0}]
    assert {a.id, a.x, a.y} == {"p_3_g_0", 15.0, 20.0}
    # B's absolute Tm span is untouched.
    assert {b.id, b.x, b.y} == {"p_3_g_1", 40.0, 20.0}
  end

  test "no-op mutation leaves dirty_objects empty; serialize short-circuits to source" do
    doc = indexed_doc()
    {:ok, doc2} = Convert.apply_visual_mutation(doc, "p_3_g_0", %{x: 10, y: 20})

    assert doc2.dirty_objects == %{}
    assert Serializer.serialize(doc2, []) == doc.source
  end

  test "mutating the Tm-positioned glyph patches the Tm translation" do
    doc = indexed_doc()
    {:ok, doc2} = Convert.apply_visual_mutation(doc, "p_3_g_1", %{x: 42, y: 25})
    {:ok, reopened} = PdfEx.open(Serializer.serialize(doc2, []))
    {:ok, reopened} = Glyphs.index(reopened)

    [a, b] = reopened.glyphs[{3, 0}]
    assert {a.x, a.y} == {10.0, 20.0}
    assert {b.x, b.y} == {42.0, 25.0}
  end

  test "unknown uid errors" do
    doc = indexed_doc()

    assert {:error, %PdfEx.Error{reason: :unknown_uid}} =
             Convert.apply_visual_mutation(doc, "p_9_g_9", %{x: 1, y: 1})
  end
end
