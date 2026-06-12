defmodule PdfEx.ObjectStreamTest do
  use ExUnit.Case, async: true
  alias PdfEx.ObjectStream

  # ObjStm header: "obj_num rel_offset" pairs, then objects at /First + rel.
  test "unpacks an object at its relative offset" do
    data = "5 0 7 11 << /A 1 >> << /B 2 >>"
    assert {:ok, %{A: 1}} = ObjectStream.unpack_object(data, 0, %{N: 2, First: 9})
    assert {:ok, %{B: 2}} = ObjectStream.unpack_object(data, 1, %{N: 2, First: 9})
  end

  test "out-of-bounds index is an error" do
    data = "5 0 << /A 1 >>"

    assert {:error, :object_index_out_of_bounds} =
             ObjectStream.unpack_object(data, 9, %{N: 1, First: 4})
  end

  # All header/dict values arrive from untrusted bytes — none may crash,
  # and invalid required keys are errors, not silent defaults.
  test "negative /First is an error, not a crash or a garbage object" do
    data = "5 0 << /A 1 >>"

    assert {:error, :malformed_object_stream} =
             ObjectStream.unpack_object(data, 0, %{N: 1, First: -50})
  end

  test "negative relative offset in header does not crash" do
    data = "5 -10 << /A 1 >>"

    assert {:error, :malformed_object_stream_header} =
             ObjectStream.unpack_object(data, 0, %{N: 1, First: 5})
  end

  test "real-number (float) relative offset does not crash" do
    data = "5 2.5 << /A 1 >>"

    assert {:error, :malformed_object_stream_header} =
             ObjectStream.unpack_object(data, 0, %{N: 1, First: 6})
  end

  test "non-integer /N and /First are errors" do
    data = "<< /A 1 >>"

    assert {:error, :malformed_object_stream} =
             ObjectStream.unpack_object(data, 0, %{N: :hostile, First: 2.5})
  end

  test "negative /N does not loop or crash" do
    assert {:error, :malformed_object_stream} =
             ObjectStream.unpack_object("anything", 0, %{N: -7, First: 0})
  end
end
