defmodule PdfEx.Font.DecoderAglTest do
  use ExUnit.Case, async: true

  alias PdfEx.COS.Name
  alias PdfEx.Font.Decoder

  # Decodes a single byte `code` whose `/Encoding /Differences` maps it to the
  # named glyph — the path that reaches glyph_name_to_char/1.
  defp decode_named(glyph) do
    d = Decoder.build_decoder(%{}, %{Differences: [65, %Name{value: glyph}]})
    Decoder.decode(<<65>>, d)
  end

  describe "AGL algorithmic glyph names" do
    test "uniXXXX resolves a BMP scalar" do
      assert decode_named("uni00E9") == "é"
      assert decode_named("uni20AC") == "€"
    end

    test "uniXXXX with multiple code units decodes each unit" do
      # f (0066) + i (0069)
      assert decode_named("uni00660069") == "fi"
    end

    test "uniXXXX decodes a surrogate pair to its astral scalar" do
      # U+1F600 as a UTF-16 surrogate pair D83D DE00
      assert decode_named("uniD83DDE00") == "😀"
    end

    test "uXXXX–uXXXXXX resolves a single Unicode scalar, incl. astral" do
      assert decode_named("u00E9") == "é"
      assert decode_named("u1F600") == "😀"
    end

    test "a .variant suffix is stripped before mapping" do
      assert decode_named("uni00E9.sc") == "é"
      # Base name in the table still resolves with a suffix.
      assert decode_named("bullet.alt") == "•"
    end

    test "the f-ligature set is complete" do
      assert decode_named("ff") == "ff"
      assert decode_named("ffi") == "ffi"
      assert decode_named("ffl") == "ffl"
    end
  end

  describe "malformed AGL names stay unmapped (empty string, never a crash)" do
    test "non-hex digits do not resolve" do
      assert decode_named("uniZZZZ") == ""
      assert decode_named("uXYZW") == ""
    end

    test "lone surrogates are rejected" do
      assert decode_named("uniD800") == ""
      assert decode_named("uD800") == ""
    end

    test "out-of-range and ordinary names stay unmapped" do
      assert decode_named("u110000") == ""
      assert decode_named("notaglyphname") == ""
    end
  end
end
