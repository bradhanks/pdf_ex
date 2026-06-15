defmodule PdfEx.COS.Serializer do
  @moduledoc false

  alias PdfEx.COS.{Reference, Stream, Name, LiteralString, HexString, PdfString}

  @spec serialize_val(any()) :: binary()
  def serialize_val(true), do: "true"
  def serialize_val(false), do: "false"
  def serialize_val(nil), do: "null"

  def serialize_val(%Reference{id: id, gen: g}), do: "#{id} #{g} R"

  def serialize_val(%Stream{dictionary: d, raw_bytes: r}),
    do: serialize_val(d) <> "\nstream\n" <> r <> "\nendstream"

  # TODO(roadmap): parsed names round-trip (the lexer keeps raw bytes, stopping
  # at delimiters), but a name built via the editing API containing a space, #,
  # or delimiter would emit unescaped invalid syntax — add #xx escaping here for
  # inserted names. Likewise hex strings: the parser normalizes them to bare
  # binaries, so they re-serialize as literal (...) rather than <...>; preserve
  # surface form for byte-exact dirty-object round-trips.
  def serialize_val(%Name{value: v}), do: "/" <> to_string(v)
  def serialize_val(%LiteralString{value: v}), do: "(" <> PdfString.escape(v) <> ")"
  def serialize_val(%HexString{value: v}), do: "<" <> v <> ">"

  def serialize_val(a) when is_atom(a), do: "/" <> Atom.to_string(a)

  def serialize_val(i) when is_integer(i), do: Integer.to_string(i)

  def serialize_val(f) when is_float(f) and abs(f) < 1.0e240,
    do: :erlang.float_to_binary(f, [:compact, decimals: 6])

  def serialize_val(f) when is_float(f), do: Integer.to_string(trunc(f)) <> ".0"

  def serialize_val(m) when is_map(m) do
    inner = Enum.map_join(m, " ", fn {k, v} -> "/#{k} #{serialize_val(v)}" end)
    "<< " <> inner <> " >>"
  end

  def serialize_val(l) when is_list(l),
    do: "[" <> Enum.map_join(l, " ", &serialize_val/1) <> "]"

  def serialize_val(b) when is_binary(b), do: "(" <> PdfString.escape(b) <> ")"
end
