defmodule PdfEx.Font.DecoderCIDTest do
  use ExUnit.Case, async: true
  alias PdfEx.Font.Decoder

  test "explicit two_byte decodes sub-256 CIDs as 2-byte" do
    d = Decoder.build_decoder(%{0x41 => "A", 0x42 => "B"}, nil, two_byte: true)
    assert Decoder.decode(<<0x00, 0x41, 0x00, 0x42>>, d) == "AB"
  end

  test "encode_cid inverts ToUnicode and packs big-endian" do
    d = Decoder.build_decoder(%{0x41 => "A", 0x42 => "B"}, nil, two_byte: true)
    assert {:ok, <<0, 0x41, 0, 0x42>>} == Decoder.encode_cid(d, "AB")
  end

  test "encode_cid on an unmapped grapheme errors" do
    d = Decoder.build_decoder(%{0x41 => "A"}, nil, two_byte: true)
    assert {:error, :unencodable_text} = Decoder.encode_cid(d, "Z")
  end
end
