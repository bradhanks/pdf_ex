defmodule PdfEx.COS.SerializerTest do
  use ExUnit.Case, async: true
  alias PdfEx.COS.Serializer
  alias PdfEx.COS.{Reference, Stream, Name, LiteralString, HexString}

  test "references, names (atom + struct), strings" do
    assert Serializer.serialize_val(%Reference{id: 12, gen: 0}) == "12 0 R"
    assert Serializer.serialize_val(:FlateDecode) == "/FlateDecode"
    assert Serializer.serialize_val(%Name{value: "XRef"}) == "/XRef"
    assert Serializer.serialize_val(%LiteralString{value: "(x)"}) == "(\\(x\\))"
    assert Serializer.serialize_val(%HexString{value: "48"}) == "<48>"
  end

  test "scalars: integer, float (no scientific notation), booleans, nil" do
    assert Serializer.serialize_val(42) == "42"
    assert Serializer.serialize_val(1.0) == "1.0"
    refute String.contains?(Serializer.serialize_val(0.0001), "e")
    assert Serializer.serialize_val(true) == "true"
    assert Serializer.serialize_val(nil) == "null"
  end

  test "dict and list" do
    assert Serializer.serialize_val(%{Type: :Catalog}) == "<< /Type /Catalog >>"
    assert Serializer.serialize_val([1, :Foo, %Reference{id: 3, gen: 0}]) == "[1 /Foo 3 0 R]"
  end

  test "stream wraps its dict" do
    s = %Stream{dictionary: %{Length: 3}, raw_bytes: "abc"}
    assert Serializer.serialize_val(s) == "<< /Length 3 >>\nstream\nabc\nendstream"
  end
end
