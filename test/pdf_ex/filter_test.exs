defmodule PdfEx.FilterTest.UpcaseCodec do
  @moduledoc false
  @behaviour PdfEx.Filter.Codec
  def names, do: [:UpcaseDecode]
  def decode(data, _parms), do: {:ok, String.upcase(data)}
end

defmodule PdfEx.FilterTest do
  use ExUnit.Case, async: false
  alias PdfEx.COS.Stream
  alias PdfEx.Filter

  defp stream(dict, bytes), do: %Stream{dictionary: dict, raw_bytes: bytes}

  describe "codec extensibility" do
    test "a codec registered via app env is dispatched without editing Filter" do
      Application.put_env(:pdf_ex, :filter_codecs, [PdfEx.FilterTest.UpcaseCodec])
      on_exit(fn -> Application.delete_env(:pdf_ex, :filter_codecs) end)

      assert {:ok, "ABC"} = Filter.decode(stream(%{Filter: :UpcaseDecode}, "abc"))
    end
  end

  describe "decode/1" do
    test "no filter: raw bytes pass through" do
      assert {:ok, "raw"} = Filter.decode(stream(%{}, "raw"))
    end

    test "single FlateDecode name" do
      compressed = :zlib.compress("hello")
      assert {:ok, "hello"} = Filter.decode(stream(%{Filter: :FlateDecode}, compressed))
    end

    test "F abbreviation is honored" do
      compressed = :zlib.compress("hello")
      assert {:ok, "hello"} = Filter.decode(stream(%{F: :FlateDecode}, compressed))
    end

    test "array form [/FlateDecode] decodes" do
      compressed = :zlib.compress("hello")
      assert {:ok, "hello"} = Filter.decode(stream(%{Filter: [:FlateDecode]}, compressed))
    end

    test "DecodeParms array runs out before filters without crashing" do
      compressed = :zlib.compress("hello")
      dict = %{Filter: [:FlateDecode], DecodeParms: []}
      assert {:ok, "hello"} = Filter.decode(stream(dict, compressed))
    end

    test "null DecodeParms entry is treated as no parameters" do
      compressed = :zlib.compress("hello")
      dict = %{Filter: [:FlateDecode], DecodeParms: [:null]}
      assert {:ok, "hello"} = Filter.decode(stream(dict, compressed))
    end

    test "chained filters apply in order" do
      double = :zlib.compress(:zlib.compress("hello"))
      dict = %{Filter: [:FlateDecode, :FlateDecode]}
      assert {:ok, "hello"} = Filter.decode(stream(dict, double))
    end

    test "chain stops at the first unsupported filter" do
      compressed = :zlib.compress("hello")
      dict = %{Filter: [:FlateDecode, :DCTDecode]}
      assert {:error, {:unsupported_filter, _}} = Filter.decode(stream(dict, compressed))
    end

    test "indirect DecodeParms reference is treated as no parameters" do
      compressed = :zlib.compress("hello")
      dict = %{Filter: :FlateDecode, DecodeParms: %PdfEx.COS.Reference{id: 5, gen: 0}}
      assert {:ok, "hello"} = Filter.decode(stream(dict, compressed))
    end

    test "unsupported filter is an error, not a crash" do
      assert {:error, {:unsupported_filter, _}} =
               Filter.decode(stream(%{Filter: :DCTDecode}, "jpeg-bytes"))
    end

    test "corrupt flate data is an error" do
      assert {:error, _} = Filter.decode(stream(%{Filter: :FlateDecode}, "not-zlib"))
    end
  end

  describe "decode_lenient/1" do
    test "falls back to raw bytes on unsupported filter" do
      assert Filter.decode_lenient(stream(%{Filter: :DCTDecode}, "jpeg")) == "jpeg"
    end

    test "falls back to raw bytes on corrupt data" do
      assert Filter.decode_lenient(stream(%{Filter: :FlateDecode}, "junk")) == "junk"
    end

    test "decodes when possible" do
      compressed = :zlib.compress("ok")
      assert Filter.decode_lenient(stream(%{Filter: :FlateDecode}, compressed)) == "ok"
    end
  end
end
