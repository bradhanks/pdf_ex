defmodule PdfEx.Filter.PredictorSafetyTest do
  use ExUnit.Case, async: true
  alias PdfEx.Filter.{FlateDecode, Predictor}

  # DecodeParms values come straight from an untrusted PDF dictionary.
  # Hostile or malformed Predictor/Columns/Colors must never raise —
  # unusable parameters degrade to passing the data through unchanged.

  test "TIFF Predictor 2 reverses horizontal differencing (1 color)" do
    # original row 10,20,25 -> diffs 10,10,5
    assert Predictor.decode(<<10, 10, 5>>, 2, 3, 1) == <<10, 20, 25>>
  end

  test "TIFF Predictor 2 differences per-component (2 colors) and resets per row" do
    # 2 columns, 2 colors (bpp 2): pixel0 = (10,20), pixel1 = (13,24)
    # diffs: 10,20, (13-10)=3,(24-20)=4 ; second row independent
    assert Predictor.decode(<<10, 20, 3, 4, 1, 2, 0, 0>>, 2, 2, 2) ==
             <<10, 20, 13, 24, 1, 2, 1, 2>>
  end

  test "TIFF Predictor 2 wraps modulo 256" do
    assert Predictor.decode(<<250, 10>>, 2, 2, 1) == <<250, 4>>
  end

  test "negative Columns does not crash" do
    assert Predictor.decode(<<0, 1, 2, 3>>, 10, -5, 1) == <<0, 1, 2, 3>>
  end

  test "zero Columns does not crash" do
    assert Predictor.decode(<<0, 1, 2, 3>>, 12, 0, 1) == <<0, 1, 2, 3>>
  end

  test "non-integer Columns does not crash" do
    assert Predictor.decode(<<0, 1, 2, 3>>, 12, 2.5, 1) == <<0, 1, 2, 3>>
  end

  test "non-integer Predictor does not crash" do
    assert Predictor.decode(<<0, 1, 2>>, %{hostile: true}, 1, 1) == <<0, 1, 2>>
    assert Predictor.decode(<<0, 1, 2>>, "12", 1, 1) == <<0, 1, 2>>
  end

  test "non-integer Colors falls back to the spec default of 1" do
    with_default = Predictor.decode(<<0, 1, 2, 3>>, 12, 1, 1)
    assert Predictor.decode(<<0, 1, 2, 3>>, 12, 1, :hostile) == with_default
  end

  test "huge Columns is bounded before allocation (allocation bomb guard)" do
    # row_bytes would be ~10^15 zeros; must return instantly with no big alloc
    assert Predictor.decode(<<0, 1, 2, 3>>, 12, 1_000_000_000_000_000, 1) == <<>>
  end

  test "huge Colors is bounded before allocation (allocation bomb guard)" do
    assert Predictor.decode(<<0, 1, 2, 3>>, 12, 1, 1_000_000_000_000_000) == <<>>
  end

  test "FlateDecode with hostile DecodeParms returns ok, not a crash" do
    compressed = :zlib.compress(<<1, 2, 3, 4>>)
    parms = %{Predictor: 12, Columns: -3, Colors: 1}
    assert {:ok, <<1, 2, 3, 4>>} = FlateDecode.decode(compressed, parms)
  end

  test "valid PNG Up predictor still decodes" do
    # Two rows of 2 columns, filter type 2 (Up): row2 = row2 + row1
    data = <<2, 10, 20, 2, 1, 2>>
    assert Predictor.decode(data, 12, 2, 1) == <<10, 20, 11, 22>>
  end
end
