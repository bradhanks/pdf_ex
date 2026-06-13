defmodule PdfEx.Font.SurgeryTest do
  use ExUnit.Case, async: true
  alias PdfEx.Font.{Surgery, TrueType}
  alias PdfEx.Support.TrueTypeBuilder, as: B

  defp font do
    B.build(["", B.simple_glyph("g1xx"), B.simple_glyph("g2yy"), B.composite_glyph(1)],
      extra: [{"zzzz", "passthrough-bytes!"}]
    )
  end

  test "subset keeps the requested glyph, empties others, re-parses" do
    {:ok, out} = Surgery.subset_truetype(font(), [1])
    {:ok, p} = TrueType.parse(out)
    assert p.num_glyphs == 4
    assert TrueType.glyph_bytes(p, 1) == B.simple_glyph("g1xx")
    assert TrueType.glyph_bytes(p, 2) == ""
    assert TrueType.glyph_bytes(p, 3) == ""
    assert byte_size(out) <= byte_size(font())
  end

  test "subset retains composite dependencies" do
    {:ok, out} = Surgery.subset_truetype(font(), [3])
    {:ok, p} = TrueType.parse(out)
    assert TrueType.glyph_bytes(p, 3) == B.composite_glyph(1)
    assert TrueType.glyph_bytes(p, 1) == B.simple_glyph("g1xx")
    assert TrueType.glyph_bytes(p, 2) == ""
  end

  test "checkSumAdjustment validates against a fresh whole-font checksum" do
    {:ok, out} = Surgery.subset_truetype(font(), [1])
    assert Surgery.valid_checksum?(out)
  end

  test "a passthrough table survives byte-identically" do
    {:ok, out} = Surgery.subset_truetype(font(), [1])
    {:ok, p} = TrueType.parse(out)
    assert p.tables["zzzz"] == "passthrough-bytes!"
  end

  test "OTTO refused" do
    assert {:error, :not_truetype} = Surgery.subset_truetype(<<0x4F54544F::32, 0::48>>, [1])
  end
end
