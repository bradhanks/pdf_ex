defmodule PdfEx.Content.GlyphEmissionTest do
  use ExUnit.Case, async: true
  alias PdfEx.Support.PdfFixtures
  alias PdfEx.Content.Interpreter
  alias PdfEx.Model.Glyph

  test "interpret_with_glyphs emits one glyph per char with span coordinates" do
    {:ok, doc} = PdfEx.open(PdfFixtures.glyph_page())
    {:ok, [page]} = PdfEx.pages(doc)

    content = "BT /F1 12 Tf 10 20 Td (A) Tj 1 0 0 1 40 20 Tm (B) Tj ET"
    %{glyphs: glyphs} = Interpreter.interpret_with_glyphs(content, doc, page.resources)

    assert [%Glyph{} = a, %Glyph{} = b] = glyphs
    assert {a.char, a.x, a.y} == {"A", 10.0, 20.0}
    assert {b.char, b.x, b.y} == {"B", 40.0, 20.0}
    assert a.char_code == ?A
    assert a.font_ref == "F1"
    assert a.font_size == 12.0
    # ids are assigned later (by PdfEx.Glyphs); the interpreter records ordinals
    assert a.id == nil
    assert {a.show_op_index, a.glyph_index} == {0, 0}
    assert {b.show_op_index, b.glyph_index} == {1, 0}
  end

  test "glyphs within one show op advance by the width approximation" do
    {:ok, doc} = PdfEx.open(PdfFixtures.glyph_page())
    {:ok, [page]} = PdfEx.pages(doc)

    content = "BT /F1 10 Tf 0 0 Td (AB) Tj ET"
    %{glyphs: [a, b]} = Interpreter.interpret_with_glyphs(content, doc, page.resources)

    assert a.x == 0.0
    assert_in_delta b.x, 10 * 0.6, 0.001
    assert {b.show_op_index, b.glyph_index} == {0, 1}
  end

  test "interpret/3 is unchanged (fragments only)" do
    {:ok, doc} = PdfEx.open(PdfFixtures.glyph_page())
    {:ok, [page]} = PdfEx.pages(doc)

    frags = Interpreter.interpret("BT /F1 12 Tf 10 20 Td (A) Tj ET", doc, page.resources)
    assert [%Interpreter.TextFragment{text: "A"}] = frags
  end
end
