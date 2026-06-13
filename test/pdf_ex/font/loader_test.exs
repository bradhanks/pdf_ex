defmodule PdfEx.Font.LoaderTest do
  use ExUnit.Case, async: true

  alias PdfEx.Font.{Loader, Metrics}
  alias PdfEx.COS.Reference
  alias PdfEx.Support.PdfBuilder

  defp doc_with(obj_strings) do
    builder = Enum.reduce(obj_strings, PdfBuilder.new(), &PdfBuilder.add_object(&2, &1))
    {:ok, doc} = PdfEx.open(PdfBuilder.build(builder))
    doc
  end

  test "loads a font dict directly into decoder + metrics" do
    doc = doc_with(["<< >>"])

    font = %{
      Subtype: :Type1,
      Widths: [600],
      FirstChar: 65,
      Encoding: %{BaseEncoding: :WinAnsiEncoding}
    }

    assert {:ok, %{dict: ^font, decoder: decoder, metrics: %Metrics{}}} = Loader.load(doc, font)
    assert is_map(decoder)
  end

  test "resolves an indirect font reference" do
    doc = doc_with(["<< /Subtype /Type1 /BaseFont /Helvetica >>"])
    assert {:ok, %{dict: dict, metrics: nil}} = Loader.load(doc, %Reference{id: 1, gen: 0})
    assert dict[:Subtype] == :Type1
  end

  test "unresolvable font -> :error" do
    doc = doc_with(["<< >>"])
    assert :error = Loader.load(doc, %Reference{id: 999, gen: 0})
  end
end
