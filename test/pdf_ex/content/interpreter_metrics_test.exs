defmodule PdfEx.Content.InterpreterMetricsTest do
  use ExUnit.Case, async: true

  alias PdfEx.Glyphs
  alias PdfEx.Support.PdfFixtures

  test "glyph x positions use real /Widths advances, not the 0.6 heuristic" do
    {:ok, doc} = PdfEx.open(PdfFixtures.widths_glyph_page())
    {:ok, indexed} = Glyphs.index(doc)

    [a, v] = indexed.glyphs |> Map.values() |> List.flatten()

    assert a.char == "A"
    assert v.char == "V"

    # 'A' starts at x = 0 (Td 0 700). 'V' starts after A's advance:
    # 900/1000 * 10 = 9.0. The 0.6 heuristic would have put it at 6.0.
    assert_in_delta a.x, 0.0, 1.0e-9
    assert_in_delta v.x, 9.0, 1.0e-9
    refute_in_delta v.x, 6.0, 1.0e-6
  end
end
