defmodule PdfEx.XRef.StreamBuilderTest do
  use ExUnit.Case, async: true
  alias PdfEx.XRef.StreamBuilder
  alias PdfEx.COS.{Stream, Name, Reference}

  test "packs entries, sets /Size = new_obj_id + 1, FlateDecode" do
    trailer = %{Root: %Reference{id: 1, gen: 0}, Prev: 500}
    offsets = %{{12, 0} => 1000, {99, 0} => 2000}
    new_obj_id = 99

    %Stream{dictionary: d, raw_bytes: raw} =
      StreamBuilder.build_xref_stream(offsets, new_obj_id, trailer)

    assert d[:Type] == %Name{value: "XRef"}
    assert d[:W] == [1, 4, 2]
    assert d[:Size] == 100
    assert d[:Filter] == %Name{value: "FlateDecode"}
    assert d[:Length] == byte_size(raw)

    payload = :zlib.uncompress(raw)
    # two 7-byte entries, sorted by id: {12,0}=1000 then {99,0}=2000
    assert payload == <<1, 1000::32, 0::16, 1, 2000::32, 0::16>>
  end

  test "free entry packs type 0 with bumped generation" do
    %Stream{raw_bytes: raw} =
      StreamBuilder.build_xref_stream(%{{7, 0} => :free}, 7, %{
        Root: %Reference{id: 1, gen: 0}
      })

    assert :zlib.uncompress(raw) == <<0, 0::32, 1::16>>
  end
end
