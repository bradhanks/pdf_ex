defmodule PdfEx.XRef.BuilderTest do
  use ExUnit.Case, async: true
  alias PdfEx.XRef.Builder

  test "contiguous ids collapse into one subsection" do
    out = Builder.build_classic_table(%{{42, 0} => 100, {43, 0} => 220})

    assert out ==
             "xref\n42 2\n" <>
               "0000000100 00000 n \n" <>
               "0000000220 00000 n \n"
  end

  test "non-contiguous ids produce separate subsections" do
    out = Builder.build_classic_table(%{{12, 0} => 50, {42, 0} => 100})
    assert out == "xref\n12 1\n0000000050 00000 n \n42 1\n0000000100 00000 n \n"
  end

  test "free entry uses type f with bumped generation" do
    out = Builder.build_classic_table(%{{7, 0} => :free})
    assert out == "xref\n7 1\n0000000000 00001 f \n"
  end

  test "every entry line is exactly 20 bytes" do
    out = Builder.build_classic_table(%{{42, 0} => 100})
    entry = "0000000100 00000 n \n"
    assert byte_size(entry) == 20
    assert String.contains?(out, entry)
  end
end
