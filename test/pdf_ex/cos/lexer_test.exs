defmodule PdfEx.COS.LexerTest do
  use ExUnit.Case, async: true

  alias PdfEx.COS.Lexer

  defp tok(bin, offset \\ 0), do: Lexer.tokenize_next(bin, offset)

  describe "whitespace and comments" do
    test "skips leading whitespace" do
      assert {:ok, {:name, "Type"}, _} = tok("   /Type")
    end

    test "skips % comments" do
      assert {:ok, {:name, "Ok"}, _} = tok("% comment\n/Ok")
    end

    test "returns :eof at end of binary" do
      assert :eof = tok("")
      assert :eof = tok("   ")
    end
  end

  describe "names" do
    test "basic name" do
      assert {:ok, {:name, "Type"}, 5} = tok("/Type")
    end

    test "name stops at whitespace" do
      assert {:ok, {:name, "Foo"}, 4} = tok("/Foo bar")
    end

    test "name stops at delimiter" do
      assert {:ok, {:name, "Foo"}, 4} = tok("/Foo/Bar")
    end
  end

  describe "numbers" do
    test "positive integer" do
      assert {:ok, {:number, 42}, _} = tok("42")
    end

    test "negative integer" do
      assert {:ok, {:number, -7}, _} = tok("-7")
    end

    test "positive float" do
      assert {:ok, {:number, 3.14}, _} = tok("3.14")
    end

    test "negative float" do
      assert {:ok, {:number, -1.5}, _} = tok("-1.5")
    end
  end

  describe "booleans and null" do
    test "true" do
      assert {:ok, {:boolean, true}, _} = tok("true")
    end

    test "false" do
      assert {:ok, {:boolean, false}, _} = tok("false")
    end

    test "null" do
      assert {:ok, :null, _} = tok("null")
    end
  end

  describe "dictionary delimiters" do
    test "dict open" do
      assert {:ok, :dict_open, 2} = tok("<<")
    end

    test "dict close" do
      assert {:ok, :dict_close, 2} = tok(">>")
    end
  end

  describe "array delimiters" do
    test "array open" do
      assert {:ok, :array_open, 1} = tok("[")
    end

    test "array close" do
      assert {:ok, :array_close, 1} = tok("]")
    end
  end

  describe "literal strings" do
    test "simple string" do
      assert {:ok, {:literal_string, "hello"}, _} = tok("(hello)")
    end

    test "nested parentheses" do
      assert {:ok, {:literal_string, "a(b)c"}, _} = tok("(a(b)c)")
    end

    test "escape sequences" do
      assert {:ok, {:literal_string, "\n\r\t"}, _} = tok("(\\n\\r\\t)")
    end

    test "octal escape" do
      assert {:ok, {:literal_string, <<65>>}, _} = tok("(\\101)")
    end
  end

  describe "hex strings" do
    test "basic hex string" do
      assert {:ok, {:hex_string, <<0xAB, 0xCD>>}, _} = tok("<ABCD>")
    end

    test "odd length hex string pads with zero" do
      assert {:ok, {:hex_string, <<0xA0>>}, _} = tok("<A>")
    end

    test "hex string with whitespace" do
      assert {:ok, {:hex_string, <<0xAB, 0xCD>>}, _} = tok("<AB CD>")
    end
  end

  describe "keywords" do
    test "obj" do
      assert {:ok, {:keyword, :obj}, _} = tok("obj")
    end

    test "endobj" do
      assert {:ok, {:keyword, :endobj}, _} = tok("endobj")
    end

    test "stream" do
      assert {:ok, {:keyword, :stream}, _} = tok("stream")
    end

    test "R" do
      assert {:ok, {:keyword, :R}, _} = tok("R")
    end
  end

  describe "offset advancement" do
    test "consecutive tokens advance offset correctly" do
      bin = "/Type /Page"
      {:ok, {:name, "Type"}, next} = tok(bin)
      assert {:ok, {:name, "Page"}, _} = tok(bin, next)
    end
  end
end
