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

  test "a long contiguous run stays a single ordered subsection" do
    offsets = Map.new(1..500, fn id -> {{id, 0}, id * 10} end)
    out = Builder.build_classic_table(offsets)

    assert String.starts_with?(out, "xref\n1 500\n")
    # 20 bytes per entry; exactly one subsection header
    assert byte_size(out) == byte_size("xref\n1 500\n") + 500 * 20
    # First and last entries appear in id order
    assert String.contains?(out, "0000000010 00000 n \n")
    assert String.ends_with?(out, "0000005000 00000 n \n")
  end

  test "every entry line is exactly 20 bytes" do
    out = Builder.build_classic_table(%{{42, 0} => 100})
    entry = "0000000100 00000 n \n"
    assert byte_size(entry) == 20
    assert String.contains?(out, entry)
  end
end
