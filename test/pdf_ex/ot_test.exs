defmodule PdfEx.OTTest do
  use ExUnit.Case, async: true

  alias PdfEx.{ContentEdit, Glyphs, Op, OT}
  alias PdfEx.OT.Addr
  alias PdfEx.Support.PdfFixtures

  defp two_run_doc do
    {:ok, doc} = PdfEx.open(PdfFixtures.two_run_line())
    {:ok, indexed} = Glyphs.index(doc)
    glyphs = indexed.glyphs |> Map.values() |> List.flatten() |> Enum.sort_by(& &1.x)
    {doc, glyphs}
  end

  test "address/resolve round-trips a uid" do
    {doc, [g | _]} = two_run_doc()
    {:ok, addr} = OT.address(doc, g.id)
    assert %Addr{op_index: 0, glyph_idx: 0} = addr
    {:ok, uid} = OT.resolve(doc, addr)
    assert uid == g.id
  end

  test "resolve returns the renumbered current uid after an earlier-run edit" do
    {doc, glyphs} = two_run_doc()
    run1_first = Enum.find(glyphs, &(&1.show_op_index == 1 and &1.glyph_index == 0))
    {:ok, addr} = OT.address(doc, run1_first.id)

    # Shorten run 0 (Hello -> Hi): renumbers run-1 glyph seqs/uids.
    {:ok, edited} = ContentEdit.replace_text(doc, hd(glyphs).id, "Hi")

    {:ok, new_uid} = OT.resolve(edited, addr)
    # addr is stable (op_index 1, glyph_idx 0); the uid string changed.
    assert new_uid != run1_first.id
    {:ok, indexed} = Glyphs.index(edited)
    g = indexed.glyphs |> Map.values() |> List.flatten() |> Enum.find(&(&1.id == new_uid))
    assert g.show_op_index == 1 and g.glyph_index == 0
  end

  test "pending + materialize round-trips an op" do
    {doc, [g | _]} = two_run_doc()
    {:ok, p} = OT.pending(doc, %Op.UpdateText{uid: g.id, text: "Z"}, 0)
    assert p.kind == :update and p.addr.op_index == 0
    {:ok, %Op.UpdateText{uid: uid, text: "Z"}} = OT.materialize(doc, p)
    assert uid == g.id
  end

  test "address of an unknown uid errors" do
    {doc, _} = two_run_doc()
    assert {:error, _} = OT.address(doc, "p_999_g_0")
  end
end
