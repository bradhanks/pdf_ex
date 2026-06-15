defmodule PdfEx.OpTest.NoOpOp do
  @moduledoc false
  @behaviour PdfEx.Op.Behaviour
  defstruct [:tag]

  @impl true
  def apply_to(%__MODULE__{}, doc), do: {:ok, doc}
end

defmodule PdfEx.OpTest do
  use ExUnit.Case, async: true

  alias PdfEx.{ContentEdit, Convert, Glyphs, Op}
  alias PdfEx.Op.{DeleteGlyph, MoveGlyph, UpdateText}
  alias PdfEx.Support.PdfFixtures

  defp glyph_doc do
    {:ok, doc} = PdfEx.open(PdfFixtures.glyph_page())
    {:ok, indexed} = Glyphs.index(doc)
    [g | _] = indexed.glyphs |> Map.values() |> List.flatten()
    {doc, g.id}
  end

  test "UpdateText dispatches to ContentEdit.replace_text" do
    {doc, uid} = glyph_doc()

    assert Op.apply_op(doc, %UpdateText{uid: uid, text: "Z"}) ==
             ContentEdit.replace_text(doc, uid, "Z")
  end

  test "MoveGlyph dispatches to Convert.apply_visual_mutation" do
    {doc, uid} = glyph_doc()

    assert Op.apply_op(doc, %MoveGlyph{uid: uid, x: 50.0, y: 60.0}) ==
             Convert.apply_visual_mutation(doc, uid, %{x: 50.0, y: 60.0})
  end

  test "DeleteGlyph dispatches to ContentEdit.delete_glyph" do
    {doc, uid} = glyph_doc()
    assert Op.apply_op(doc, %DeleteGlyph{uid: uid}) == ContentEdit.delete_glyph(doc, uid)
  end

  test "unknown op -> {:error, :unknown_op}" do
    {doc, _uid} = glyph_doc()
    assert {:error, %PdfEx.Error{reason: :unknown_op}} = Op.apply_op(doc, :nonsense)
  end

  test "a struct that does not implement the behaviour -> {:error, :unknown_op}" do
    {doc, _uid} = glyph_doc()

    assert {:error, %PdfEx.Error{reason: :unknown_op}} =
             Op.apply_op(doc, %PdfEx.COS.Reference{id: 1, gen: 0})
  end

  test "a new op implementing PdfEx.Op.Behaviour dispatches without editing Op" do
    {doc, _uid} = glyph_doc()
    assert {:ok, ^doc} = Op.apply_op(doc, %PdfEx.OpTest.NoOpOp{tag: :x})
  end
end
