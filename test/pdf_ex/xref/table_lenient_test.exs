defmodule PdfEx.XRef.TableLenientTest do
  use ExUnit.Case, async: true
  alias PdfEx.XRef.Table

  # Found by the real-PDF corpus: hand-built PDFs emit 19-byte xref entries
  # (bare LF instead of the spec's 2-byte EOL). Viewers accept them; so do we.
  test "19-byte entries (LF-only EOL) parse" do
    xref =
      "xref\n0 3\n" <>
        "0000000000 65535 f\n" <>
        "0000000009 00000 n\n" <>
        "0000000052 00000 n\n" <>
        "trailer\n<< /Size 3 /Root 1 0 R >>\n"

    assert {:ok, entries, trailer, _next} = Table.parse(xref, 0)
    assert entries[{1, 0}] == {:resolved, 9}
    assert entries[{2, 0}] == {:resolved, 52}
    assert trailer[:Size] == 3
  end

  test "space-padded (non-conformant) offset fields parse instead of truncating" do
    xref =
      "xref\n0 3\n" <>
        "0000000000 65535 f \n" <>
        (String.pad_trailing("123", 10) <> " 00000 n \n") <>
        "0000000052 00000 n \n" <>
        "trailer\n<< /Size 3 /Root 1 0 R >>\n"

    assert {:ok, entries, _trailer, _next} = Table.parse(xref, 0)
    assert entries[{1, 0}] == {:resolved, 123}
    # The section is not truncated: the entry after the padded one survives.
    assert entries[{2, 0}] == {:resolved, 52}
  end

  test "spec-conforming 20-byte entries still parse" do
    xref =
      "xref\n0 2\n" <>
        "0000000000 65535 f \n" <>
        "0000000009 00000 n \n" <>
        "trailer\n<< /Size 2 /Root 1 0 R >>\n"

    assert {:ok, entries, _trailer, _next} = Table.parse(xref, 0)
    assert entries[{1, 0}] == {:resolved, 9}
  end

  test "garbage where digits belong errors instead of raising" do
    xref = "xref\n0 1\nXXXXXXXXXX YYYYY n \ntrailer\n<< /Size 1 >>\n"
    assert {:error, :malformed_xref_table} = Table.parse(xref, 0)
  end

  test "a negative offset entry parses leniently and is deref-safe (no later crash)" do
    xref =
      "xref\n0 2\n" <>
        "0000000000 65535 f \n" <>
        "-000000005 00000 n \n" <>
        "trailer\n<< /Size 2 /Root 1 0 R >>\n"

    # The section is not truncated and parsing does not raise. The negative
    # offset is deref-safe because Lexer.tokenize_next guards offset < 0 (see
    # the negative-lexer-offset regression test).
    assert {:ok, _entries, _trailer, _next} = Table.parse(xref, 0)
  end
end
