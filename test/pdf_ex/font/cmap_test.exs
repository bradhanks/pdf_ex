defmodule PdfEx.Font.CMapTest do
  use ExUnit.Case, async: true

  alias PdfEx.Font.CMap

  describe "parse/1" do
    test "returns empty map for empty binary" do
      assert CMap.parse("") == %{}
    end

    test "returns empty map for non-binary" do
      assert CMap.parse(nil) == %{}
    end

    test "parses a single bfchar mapping" do
      cmap = """
      /CIDInit /ProcSet findresource begin
      beginbfchar
      <0041> <0041>
      endbfchar
      end
      """

      result = CMap.parse(cmap)
      assert result[0x41] == "A"
    end

    test "parses multiple bfchar mappings" do
      cmap = """
      beginbfchar
      <0041> <0041>
      <0042> <0042>
      <0043> <0043>
      endbfchar
      """

      result = CMap.parse(cmap)
      assert result[0x41] == "A"
      assert result[0x42] == "B"
      assert result[0x43] == "C"
    end

    test "parses a bfrange mapping" do
      cmap = """
      beginbfrange
      <0041> <005A> <0041>
      endbfrange
      """

      result = CMap.parse(cmap)
      assert result[0x41] == "A"
      assert result[0x5A] == "Z"
      assert result[0x4D] == "M"
    end

    test "parses multiple bfrange sections" do
      cmap = """
      beginbfrange
      <0041> <005A> <0041>
      endbfrange
      beginbfrange
      <0061> <007A> <0061>
      endbfrange
      """

      result = CMap.parse(cmap)
      assert result[0x41] == "A"
      assert result[0x61] == "a"
      assert result[0x7A] == "z"
    end

    test "merges bfchar and bfrange mappings" do
      cmap = """
      beginbfchar
      <0020> <0020>
      endbfchar
      beginbfrange
      <0041> <005A> <0041>
      endbfrange
      """

      result = CMap.parse(cmap)
      assert result[0x20] == " "
      assert result[0x41] == "A"
    end

    test "handles two-byte source codes" do
      cmap = """
      beginbfchar
      <0101> <0041>
      endbfchar
      """

      result = CMap.parse(cmap)
      assert result[0x0101] == "A"
    end

    test "handles unicode beyond BMP via UTF-16 big-endian" do
      # U+4E2D (中) encoded as UTF-16BE: 4E 2D
      cmap = """
      beginbfchar
      <0001> <4E2D>
      endbfchar
      """

      result = CMap.parse(cmap)
      assert result[1] == "中"
    end

    test "handles lowercase hex digits" do
      cmap = """
      beginbfchar
      <0041> <0061>
      endbfchar
      """

      result = CMap.parse(cmap)
      assert result[0x41] == "a"
    end
  end
end
