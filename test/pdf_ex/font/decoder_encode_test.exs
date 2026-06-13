defmodule PdfEx.Font.DecoderEncodeTest do
  use ExUnit.Case, async: true

  alias PdfEx.Font.Decoder

  test "ASCII round-trips through a WinAnsi decoder" do
    d = Decoder.build_decoder(%{}, %{BaseEncoding: :WinAnsiEncoding})
    assert Decoder.encode(d, "Hello") == {:ok, "Hello"}
    assert Decoder.decode(elem(Decoder.encode(d, "Hello"), 1), d) == "Hello"
  end

  test "WinAnsi upper-range glyph encodes to its CP1252 byte" do
    d = Decoder.build_decoder(%{}, %{BaseEncoding: :WinAnsiEncoding})
    # "€" is byte 128 in WinAnsi (see @win_ansi_overrides)
    assert {:ok, <<128>>} == Decoder.encode(d, "€")
  end

  test "/Differences encoding round-trips a remapped code" do
    # code 65 -> "bullet" ("•")
    d = Decoder.build_decoder(%{}, %{Differences: [65, %PdfEx.COS.Name{value: "bullet"}]})
    assert {:ok, <<65>>} == Decoder.encode(d, "•")
  end

  test "a grapheme with no byte mapping -> :unencodable_text" do
    d = Decoder.build_decoder(%{}, %{BaseEncoding: :WinAnsiEncoding})
    assert {:error, :unencodable_text} = Decoder.encode(d, "→")
  end
end
