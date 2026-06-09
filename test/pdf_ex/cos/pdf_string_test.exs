defmodule PdfEx.COS.PdfStringTest do
  use ExUnit.Case, async: true
  alias PdfEx.COS.PdfString

  test "escapes backslash, then parens, per ISO 32000" do
    assert PdfString.escape("a\\b") == "a\\\\b"
    assert PdfString.escape("(x)") == "\\(x\\)"
    assert PdfString.escape("plain") == "plain"
  end
end
