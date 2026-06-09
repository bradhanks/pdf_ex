defmodule PdfEx.Content.TokensTest do
  use ExUnit.Case, async: true
  alias PdfEx.Content.Tokens

  test "ops carry operands, operator, and contiguous byte regions" do
    content = "BT /F1 12 Tf 10 20 Td (A) Tj ET"
    ops = Tokens.parse_ops(content)

    assert Enum.map(ops, & &1.operator) == [:BT, :Tf, :Td, :Tj, :ET]

    td = Enum.at(ops, 2)
    assert td.operands == [{:number, 10}, {:number, 20}]
    {start, stop} = td.region
    assert binary_part(content, start, stop - start) == " 10 20 Td"

    # Regions tile the binary: each op starts where the previous stopped.
    Enum.reduce(ops, 0, fn op, prev_stop ->
      {start, stop} = op.region
      assert start == prev_stop
      stop
    end)
  end

  test "TJ arrays are a single operand" do
    ops = Tokens.parse_ops("BT [ (A) -120 (B) ] TJ ET")
    tj = Enum.at(ops, 1)
    assert tj.operator == :TJ
    assert [[{:literal_string, "A"}, {:number, -120}, {:literal_string, "B"}]] = tj.operands
  end

  test "junk bytes between ops do not crash; trailing operands without operator are dropped" do
    assert Tokens.parse_ops("10 20") == []
  end
end
