defmodule PdfEx.Font.MetricsTest do
  use ExUnit.Case, async: true

  alias PdfEx.Font.Metrics
  alias PdfEx.COS.Reference
  alias PdfEx.Support.PdfBuilder

  # Build a one-object doc whose object 1 is `dict`, so a Reference{1,0}
  # resolves to it — lets us test indirect /Widths and /FontDescriptor.
  defp doc_with(obj_strings) do
    builder = Enum.reduce(obj_strings, PdfBuilder.new(), &PdfBuilder.add_object(&2, &1))
    {:ok, doc} = PdfEx.open(PdfBuilder.build(builder))
    doc
  end

  test "advance_of uses /Widths scaled by font size / 1000" do
    font = %{Widths: [600, 500, 250], FirstChar: 65}
    {:ok, m} = Metrics.from_font_dict(doc_with(["<< >>"]), font)

    # code 65 ('A') -> 600/1000 * 12 = 7.2
    assert_in_delta Metrics.advance_of(m, 65, 12.0), 7.2, 1.0e-9
    # code 66 ('B') -> 500/1000 * 12 = 6.0
    assert_in_delta Metrics.advance_of(m, 66, 12.0), 6.0, 1.0e-9
  end

  test "codes outside /Widths fall back to /MissingWidth from /FontDescriptor" do
    doc = doc_with(["<< /MissingWidth 333 >>"])
    font = %{Widths: [600], FirstChar: 65, FontDescriptor: %Reference{id: 1, gen: 0}}
    {:ok, m} = Metrics.from_font_dict(doc, font)

    # code 90 not in widths -> 333/1000 * 10 = 3.33
    assert_in_delta Metrics.advance_of(m, 90, 10.0), 3.33, 1.0e-9
  end

  test "indirect /Widths array reference resolves (corpus lesson)" do
    doc = doc_with(["[600 600 600]"])
    font = %{Widths: %Reference{id: 1, gen: 0}, FirstChar: 65}
    {:ok, m} = Metrics.from_font_dict(doc, font)
    assert_in_delta Metrics.advance_of(m, 65, 1000.0), 600.0, 1.0e-9
  end

  test "no /Widths -> error; advance_of(nil, ...) is the 0.6 heuristic" do
    assert {:error, _} = Metrics.from_font_dict(doc_with(["<< >>"]), %{Subtype: :Type1})
    assert_in_delta Metrics.advance_of(nil, 65, 12.0), 7.2, 1.0e-9
  end
end
