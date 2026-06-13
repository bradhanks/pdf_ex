defmodule PdfEx.COS.KnownNamesTest do
  use ExUnit.Case, async: true
  alias PdfEx.COS.Parser

  # The interning invariant depends on these atoms being registered when the
  # PARSER loads — not when some later module (Filter, Decoder, ...) happens
  # to load. A literal elsewhere is not enough: in a fresh VM the first
  # document is parsed before those modules exist, and a missed name becomes
  # a binary key that downstream lookups silently miss (this exact failure
  # shipped once: /Filter on a first-parsed xref stream).
  test "every name the engine inspects is in the parser's canonical list" do
    inspected = ~w(
      Filter F DecodeParms DP FlateDecode Predictor Columns Colors
      Type XRef ObjStm N First W Index Size Prev Length
      Root Pages Page Kids Count Parent MediaBox CropBox Resources Rotate
      Contents Info ID Encrypt
      Font ToUnicode Encoding BaseEncoding Differences
      Subtype Type0 Widths FirstChar MissingWidth FontDescriptor
      CIDToGIDMap DW DescendantFonts Identity
    )a

    missing = inspected -- Parser.known_names()
    assert missing == [], "names inspected by the engine but not registered: #{inspect(missing)}"
  end

  test "known names intern as atom dict keys and atom values" do
    {:ok, dict, _next} = Parser.parse("<< /Filter /FlateDecode /Predictor 12 >>", 0)
    assert dict[:Filter] == :FlateDecode
    assert dict[:Predictor] == 12
  end

  test "unknown names stay binary keys and Name-struct values" do
    {:ok, dict, _next} = Parser.parse("<< /HostileKeyXyz /HostileValXyz >>", 0)
    assert dict["HostileKeyXyz"] == %PdfEx.COS.Name{value: "HostileValXyz"}
  end
end
