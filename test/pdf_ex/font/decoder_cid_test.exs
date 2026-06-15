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

  test "encode_cid rejects a grapheme reachable only via a >2-byte code (no silent truncation)" do
    # 0x10041 would truncate to 0x0041 under <<code::16>> — must not encode "Z".
    d = Decoder.build_decoder(%{0x10041 => "Z"}, nil, two_byte: true)
    assert {:error, :unencodable_text} = Decoder.encode_cid(d, "Z")
  end

  test "encode_cid still encodes a normal code when an oversized code is also present" do
    d = Decoder.build_decoder(%{0x41 => "A", 0x10041 => "Z"}, nil, two_byte: true)
    assert {:ok, <<0, 0x41>>} == Decoder.encode_cid(d, "A")
  end
end
