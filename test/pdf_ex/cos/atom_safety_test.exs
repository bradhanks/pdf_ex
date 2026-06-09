defmodule PdfEx.COS.AtomSafetyTest do
  # async: false — atom_count assertions read global VM state and would race
  # with atoms interned by concurrently-loading test modules.
  use ExUnit.Case, async: false

  alias PdfEx.COS.{Parser, Name}

  # CLAUDE.md §3: never String.to_atom/1 on untrusted input. Known names
  # (referenced anywhere in compiled code) intern to existing atoms; unknown
  # names must stay as binaries (dict keys) or %Name{} (values).

  defp parse(bin), do: Parser.parse(bin, 0)

  test "known name value still becomes an atom" do
    assert {:ok, :Catalog, _} = parse("/Catalog")
  end

  test "unknown name value becomes a %Name{} struct, not an atom" do
    # Build the name at runtime so the atom cannot exist as a compile literal.
    raw = "/" <> "Zq" <> Integer.to_string(:erlang.unique_integer([:positive]))
    assert {:ok, %Name{value: value}, _} = parse(raw)
    assert "/" <> value == raw
  end

  test "unknown dict key stays a binary key" do
    key = "Qk" <> Integer.to_string(:erlang.unique_integer([:positive]))
    assert {:ok, dict, _} = parse("<< /" <> key <> " 7 /Type /Page >>")
    assert dict[key] == 7
    assert dict[:Type] == :Page
  end

  test "parsing many unique names does not grow the atom table" do
    base = :erlang.unique_integer([:positive])

    payload =
      Enum.map_join(1..500, " ", fn i -> "/Leak#{base}x#{i}" end)

    before_count = :erlang.system_info(:atom_count)
    {:ok, _list, _} = parse("[" <> payload <> "]")
    grown = :erlang.system_info(:atom_count) - before_count

    # Allow incidental atoms from lazily-loaded modules, but not one per name.
    assert grown < 50
  end

  test "unknown lexer keyword does not intern an atom" do
    alias PdfEx.COS.Lexer

    # Warm-up: first rescue path lazily loads modules, which interns atoms once.
    {:ok, {:keyword, warm}, _} = Lexer.tokenize_next("qzwarmup0junk", 0)
    assert is_binary(warm)

    before_count = :erlang.system_info(:atom_count)

    for i <- 1..100 do
      word = "qz#{:erlang.unique_integer([:positive])}x#{i}junk"
      {:ok, {:keyword, kw}, _} = Lexer.tokenize_next(word, 0)
      assert is_binary(kw)
    end

    assert :erlang.system_info(:atom_count) - before_count < 10
  end

  test "binary dict keys and %Name{} values serialize losslessly" do
    alias PdfEx.COS.Serializer

    assert Serializer.serialize_val(%{"CustomKey" => %Name{value: "CustomVal"}}) ==
             "<< /CustomKey /CustomVal >>"
  end
end
