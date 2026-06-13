defmodule PdfEx.ContentEditCIDTest do
  use ExUnit.Case, async: true
  alias PdfEx.{ContentEdit, Glyphs, Serializer}
  alias PdfEx.Support.PdfFixtures

  defp first_uid(doc) do
    {:ok, indexed} = Glyphs.index(doc)
    [g | _] = indexed.glyphs |> Map.values() |> List.flatten() |> Enum.sort_by(& &1.glyph_index)
    {indexed, g.id, g.char}
  end

  test "Identity-H run decodes to ABC" do
    {:ok, doc} = PdfEx.open(PdfFixtures.identity_h_abc())
    {_indexed, uid, char} = first_uid(doc)
    assert char == "A"
    assert {:ok, "ABC"} = ContentEdit.run_text(doc, uid)
  end

  test "replace_text edits Identity-H text and round-trips as a hex string" do
    {:ok, doc} = PdfEx.open(PdfFixtures.identity_h_abc())
    {indexed, uid, _} = first_uid(doc)

    {:ok, edited} = ContentEdit.replace_text(indexed, uid, "CBA")
    assert Map.keys(edited.dirty_objects) == [{4, 0}]

    {:ok, %PdfEx.COS.Stream{raw_bytes: bytes}} = PdfEx.Resolver.resolve(edited, {4, 0})
    assert bytes =~ "<004300420041>"

    out = Serializer.serialize(edited)
    {:ok, reopened} = PdfEx.open(out)
    {:ok, text} = PdfEx.extract_text(reopened)
    assert text =~ "CBA"
  end

  test "Type0 without /ToUnicode stays refused" do
    {:ok, doc} = PdfEx.open(PdfFixtures.type0_no_tounicode())
    {_indexed, uid, _} = first_uid(doc)

    assert {:error, %PdfEx.Error{reason: :cid_editing_unsupported}} =
             ContentEdit.replace_text(doc, uid, "B")
  end
end
