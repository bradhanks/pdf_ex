defmodule PdfEx.COS.ParserTest do
  use ExUnit.Case, async: true

  alias PdfEx.COS.{Parser, Reference}

  defp parse(bin), do: Parser.parse(bin, 0)

  describe "scalars" do
    test "integer" do
      assert {:ok, 42, _} = parse("42")
    end

    test "float" do
      assert {:ok, 3.14, _} = parse("3.14")
    end

    test "boolean true" do
      assert {:ok, true, _} = parse("true")
    end

    test "boolean false" do
      assert {:ok, false, _} = parse("false")
    end

    test "null becomes nil" do
      assert {:ok, nil, _} = parse("null")
    end

    test "name becomes atom" do
      assert {:ok, :Catalog, _} = parse("/Catalog")
    end

    test "literal string" do
      assert {:ok, "hello", _} = parse("(hello)")
    end

    test "hex string" do
      assert {:ok, <<0xFF>>, _} = parse("<FF>")
    end
  end

  describe "indirect references" do
    test "N G R becomes Reference struct" do
      assert {:ok, %Reference{id: 5, gen: 0}, _} = parse("5 0 R")
    end

    test "non-reference integers are returned as-is" do
      assert {:ok, 1, _} = parse("1")
    end
  end

  describe "arrays" do
    test "empty array" do
      assert {:ok, [], _} = parse("[]")
    end

    test "integer array" do
      assert {:ok, [1, 2, 3], _} = parse("[1 2 3]")
    end

    test "mixed array" do
      assert {:ok, [:Foo, "bar", 42], _} = parse("[/Foo (bar) 42]")
    end

    test "array with reference" do
      assert {:ok, [%Reference{id: 1, gen: 0}], _} = parse("[1 0 R]")
    end
  end

  describe "dictionaries" do
    test "empty dict" do
      assert {:ok, %{}, _} = parse("<< >>")
    end

    test "single key" do
      assert {:ok, %{Type: :Page}, _} = parse("<< /Type /Page >>")
    end

    test "multiple keys" do
      assert {:ok, %{Type: :Catalog, Pages: %Reference{id: 2, gen: 0}}, _} =
               parse("<< /Type /Catalog /Pages 2 0 R >>")
    end

    test "nested dict" do
      assert {:ok, %{Resources: %{Font: %{}}}, _} =
               parse("<< /Resources << /Font << >> >> >>")
    end
  end

  describe "indirect objects" do
    test "wraps value in object header/footer" do
      assert {:ok, {1, 0, :Catalog}, _} =
               Parser.parse_indirect_object("1 0 obj\n/Catalog\nendobj", 0)
    end

    test "parses dict indirect object" do
      bin = "2 0 obj\n<< /Type /Pages /Count 0 /Kids [] >>\nendobj"

      assert {:ok, {2, 0, %{Type: :Pages, Count: 0, Kids: []}}, _} =
               Parser.parse_indirect_object(bin, 0)
    end
  end
end
