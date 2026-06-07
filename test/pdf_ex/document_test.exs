defmodule PdfEx.DocumentTest do
  use ExUnit.Case, async: true

  test "new fields default safely" do
    doc = %PdfEx.Document{}
    assert doc.revision_xref_offset == nil
    assert doc.xref_style == nil
    assert doc.dirty_objects == %{}
  end

  test "COS string wrappers carry a binary value" do
    assert %PdfEx.COS.LiteralString{value: "hi"}.value == "hi"
    assert %PdfEx.COS.HexString{value: "48"}.value == "48"
  end
end
