defmodule PdfEx.OTSessionTest do
  use ExUnit.Case, async: false

  alias PdfEx.{Glyphs, Op, OT, Session}
  alias PdfEx.Support.PdfFixtures

  defp open_two_run do
    {:ok, doc} = PdfEx.open(PdfFixtures.two_run_line())
    {:ok, indexed} = Glyphs.index(doc)
    glyphs = indexed.glyphs |> Map.values() |> List.flatten() |> Enum.sort_by(& &1.x)
    {:ok, id} = Session.open(doc)
    {id, doc, glyphs}
  end

  defp run_first(glyphs, op_index),
    do: Enum.find(glyphs, &(&1.show_op_index == op_index and &1.glyph_index == 0))

  test "version starts at 0 and increments per applied submit" do
    {id, doc, glyphs} = open_two_run()
    assert Session.version(id) == 0

    {:ok, pa} = OT.pending(doc, %Op.UpdateText{uid: run_first(glyphs, 0).id, text: "Hi"}, 0)
    assert {:ok, %Op.UpdateText{}, 1} = Session.submit_op(id, pa)
    assert Session.version(id) == 1
    Session.close(id)
  end

  test "concurrent different-run edits both survive (intention preserved)" do
    {id, doc, glyphs} = open_two_run()

    {:ok, pa} = OT.pending(doc, %Op.UpdateText{uid: run_first(glyphs, 0).id, text: "Aaa"}, 0)
    {:ok, pb} = OT.pending(doc, %Op.UpdateText{uid: run_first(glyphs, 1).id, text: "Bbb"}, 0)

    {:ok, _, 1} = Session.submit_op(id, pa)
    {:ok, _, 2} = Session.submit_op(id, pb)

    {:ok, final} = Session.fetch(id)
    out = PdfEx.Serializer.serialize(final)
    {:ok, reopened} = PdfEx.open(out)
    {:ok, text} = PdfEx.extract_text(reopened)
    assert text =~ "Aaa"
    assert text =~ "Bbb"
    refute text =~ "Hello"
    refute text =~ "World"
    Session.close(id)
  end

  test "concurrent same-run updates: second is a no-op (LWW)" do
    {id, doc, glyphs} = open_two_run()
    uid0 = run_first(glyphs, 0).id

    {:ok, pa} = OT.pending(doc, %Op.UpdateText{uid: uid0, text: "First"}, 0)
    {:ok, pb} = OT.pending(doc, %Op.UpdateText{uid: uid0, text: "Second"}, 0)

    {:ok, _, 1} = Session.submit_op(id, pa)
    assert {:ok, :noop, 1} = Session.submit_op(id, pb)

    {:ok, final} = Session.fetch(id)
    {:ok, reopened} = PdfEx.open(PdfEx.Serializer.serialize(final))
    {:ok, text} = PdfEx.extract_text(reopened)
    assert text =~ "First"
    refute text =~ "Second"
    Session.close(id)
  end

  test "submitting an op whose base_version is ahead of the session is rejected, not mis-applied" do
    {id, doc, glyphs} = open_two_run()

    {:ok, p} = OT.pending(doc, %Op.UpdateText{uid: run_first(glyphs, 0).id, text: "X"}, 5)
    assert {:error, %PdfEx.Error{reason: :version_desync}} = Session.submit_op(id, p)
    assert Session.version(id) == 0
    Session.close(id)
  end

  test "the OT log is bounded; a submit older than the retained window is rejected" do
    Application.put_env(:pdf_ex, :max_ot_log, 2)
    on_exit(fn -> Application.delete_env(:pdf_ex, :max_ot_log) end)

    {id, doc, glyphs} = open_two_run()
    uid = run_first(glyphs, 0).id

    # Three accepted moves on the same glyph advance the version to 3; with a
    # cap of 2, the version-1 entry is pruned and the floor advances past 0.
    for _ <- 1..3 do
      {:ok, p} = OT.pending(doc, %Op.MoveGlyph{uid: uid, x: 10.0, y: 10.0}, 0)
      assert {:ok, _op, _v} = Session.submit_op(id, p)
    end

    {:ok, stale} = OT.pending(doc, %Op.MoveGlyph{uid: uid, x: 5.0, y: 5.0}, 0)
    assert {:error, %PdfEx.Error{reason: :version_desync}} = Session.submit_op(id, stale)

    Session.close(id)
  end

  test "concurrent same-run deletes land on the correct shifted glyphs" do
    {:ok, doc} = PdfEx.open(PdfFixtures.abcde_run())
    {:ok, indexed} = Glyphs.index(doc)
    glyphs = indexed.glyphs |> Map.values() |> List.flatten() |> Enum.sort_by(& &1.glyph_index)
    {:ok, id} = Session.open(doc)

    a = Enum.at(glyphs, 0)
    c = Enum.at(glyphs, 2)
    {:ok, pa} = OT.pending(doc, %Op.DeleteGlyph{uid: a.id}, 0)
    {:ok, pc} = OT.pending(doc, %Op.DeleteGlyph{uid: c.id}, 0)

    {:ok, _, 1} = Session.submit_op(id, pa)
    {:ok, _, 2} = Session.submit_op(id, pc)

    {:ok, final} = Session.fetch(id)
    {:ok, reopened} = PdfEx.open(PdfEx.Serializer.serialize(final))
    {:ok, text} = PdfEx.extract_text(reopened)
    # A and C deleted; B, D, E remain.
    assert text =~ "BDE"
    Session.close(id)
  end
end
