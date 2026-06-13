defmodule PdfEx.Font.CIDMetricsTest do
  use ExUnit.Case, async: true
  alias PdfEx.Font.CIDMetrics
  alias PdfEx.Support.PdfBuilder

  defp doc,
    do:
      PdfBuilder.new()
      |> PdfBuilder.add_object("<< >>")
      |> PdfBuilder.build()
      |> PdfEx.open()
      |> elem(1)

  test "parses c [w...] form + /DW default" do
    {:ok, m} = CIDMetrics.from_descendant(doc(), %{W: [65, [500, 600]], DW: 1000})
    assert_in_delta CIDMetrics.advance_of(m, 65, 1000.0), 500.0, 1.0e-9
    assert_in_delta CIDMetrics.advance_of(m, 66, 1000.0), 600.0, 1.0e-9
    assert_in_delta CIDMetrics.advance_of(m, 99, 1000.0), 1000.0, 1.0e-9
  end

  test "parses c_first c_last w range form" do
    {:ok, m} = CIDMetrics.from_descendant(doc(), %{W: [10, 12, 250], DW: 1000})
    assert_in_delta CIDMetrics.advance_of(m, 11, 1000.0), 250.0, 1.0e-9
  end

  test "advance_of(nil, ...) falls back to 1em" do
    assert_in_delta CIDMetrics.advance_of(nil, 5, 12.0), 12.0, 1.0e-9
  end
end
