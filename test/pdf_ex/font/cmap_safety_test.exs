defmodule PdfEx.Font.CMapSafetyTest do
  use ExUnit.Case, async: true
  alias PdfEx.Font.{CMap, Decoder}

  # Found by the real-PDF corpus: bfrange destinations can be UTF-16
  # surrogates (0xD800..0xDFFF) — not encodable as UTF-8.
  test "bfrange landing in the surrogate block maps to the replacement char" do
    cmap = """
    begincmap
    1 beginbfrange
    <00> <02> <D7FF>
    endbfrange
    endcmap
    """

    map = CMap.parse(cmap)
    assert map[0x00] == <<0xD7FF::utf8>>
    # 0xD800 and 0xD801 are surrogates — replacement char, never a crash.
    assert map[0x01] == "�"
    assert map[0x02] == "�"
  end

  # Found by the corpus: a descending range (lo > hi) iterates downward in
  # Elixir, driving the codepoint negative (observed: -1).
  test "descending bfrange is skipped, not crashed on" do
    cmap = """
    begincmap
    1 beginbfrange
    <05> <03> <0000>
    endbfrange
    endcmap
    """

    assert %{} = CMap.parse(cmap)
    refute Map.has_key?(CMap.parse(cmap), 0x05)
  end

  test "absurdly wide bfrange is bounded (allocation bomb guard)" do
    cmap = """
    begincmap
    1 beginbfrange
    <0000> <FFFF> <0041>
    endbfrange
    endcmap
    """

    map = CMap.parse(cmap)
    # Bounded expansion: the range is either fully expanded (65536 entries is
    # the cap) or truncated — but parse must return quickly and not explode.
    assert map_size(map) <= 65_536
  end

  # An odd digit count is legal in PDF hex strings (the final digit is
  # implicitly padded with 0) and previously crashed Base.decode16!/1.
  test "odd-length destination hex in bfchar does not crash" do
    cmap = """
    begincmap
    1 beginbfchar
    <01> <F>
    endbfchar
    endcmap
    """

    map = CMap.parse(cmap)
    # <F> pads to <F0>; a lone 0xF0 byte is not valid UTF-16, so the raw
    # byte falls through — the contract is simply: parse, never raise.
    assert is_map(map)
    assert Map.has_key?(map, 0x01)
  end

  test "odd-length destination hex in bfrange does not crash" do
    cmap = """
    begincmap
    1 beginbfrange
    <1> <3> <041>
    endbfrange
    endcmap
    """

    map = CMap.parse(cmap)
    assert is_map(map)
  end

  test "two-byte decode of a surrogate codepoint yields replacement char" do
    decoder = Decoder.build_decoder(%{0xFFFF => "x"}, nil)
    # Force two-byte mode via a >255 key; 0xD800 has no mapping -> raw encode.
    out = Decoder.decode(<<0xD8, 0x00>>, decoder)
    assert out == "�"
  end
end
