defmodule PdfEx.Font.TrueTypeTest do
  use ExUnit.Case, async: true
  alias PdfEx.Font.TrueType
  alias PdfEx.Support.TrueTypeBuilder, as: B

  defp font do
    B.build(["", B.simple_glyph("g1xx"), B.simple_glyph("g2yy"), B.composite_glyph(1)])
  end

  test "parses numGlyphs, loca, and per-glyph bytes" do
    {:ok, p} = TrueType.parse(font())
    assert p.num_glyphs == 4
    assert TrueType.glyph_bytes(p, 0) == ""
    assert TrueType.glyph_bytes(p, 1) == B.simple_glyph("g1xx")
    assert TrueType.glyph_bytes(p, 3) == B.composite_glyph(1)
  end

  test "composite closure pulls in components" do
    {:ok, p} = TrueType.parse(font())
    assert TrueType.closure(p, [3]) == MapSet.new([1, 3])
    assert TrueType.closure(p, [2]) == MapSet.new([2])
    assert TrueType.closure(p, [1, 2]) == MapSet.new([1, 2])
  end

  test "OTTO (CFF) is refused" do
    assert {:error, :not_truetype} = TrueType.parse(<<0x4F54544F::32, 0::16, 0::48>>)
  end

  test "garbage is refused without crashing" do
    assert {:error, _} = TrueType.parse(<<0, 1, 2>>)
    assert {:error, _} = TrueType.parse("not a font at all")
  end
end
