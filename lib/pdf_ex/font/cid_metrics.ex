defmodule PdfEx.Font.CIDMetrics do
  @moduledoc false

  alias PdfEx.{Document, Error, Resolver}
  alias PdfEx.COS.Reference

  @type t :: %__MODULE__{widths: %{non_neg_integer() => number()}, default_width: number()}
  defstruct widths: %{}, default_width: 1000

  @spec from_descendant(Document.t(), map()) :: {:ok, t()} | {:error, Error.t()}
  def from_descendant(%Document{} = doc, dict) when is_map(dict) and not is_struct(dict) do
    widths = parse_w(deref(doc, dict[:W]), %{})
    {:ok, %__MODULE__{widths: widths, default_width: default_width(deref(doc, dict[:DW]))}}
  end

  def from_descendant(_doc, _dict), do: {:error, Error.new(:no_cid_widths)}

  defp default_width(dw) when is_number(dw), do: dw
  defp default_width(_), do: 1000

  @spec advance_of(t() | nil, non_neg_integer(), number()) :: float()
  def advance_of(nil, _cid, font_size), do: font_size * 1.0

  def advance_of(%__MODULE__{} = m, cid, font_size),
    do: Map.get(m.widths, cid, m.default_width) / 1000.0 * font_size

  defp parse_w([c, list | rest], acc) when is_integer(c) and is_list(list) do
    acc =
      list
      |> Enum.with_index()
      |> Enum.reduce(acc, fn
        {w, i}, a when is_number(w) -> Map.put(a, c + i, w)
        _entry, a -> a
      end)

    parse_w(rest, acc)
  end

  defp parse_w([cf, cl, w | rest], acc)
       when is_integer(cf) and is_integer(cl) and is_number(w),
       do: parse_w(rest, add_range(acc, cf, cl, w))

  defp parse_w(_other, acc), do: acc

  defp add_range(acc, cf, cl, w) when cl >= cf and cl - cf <= 0xFFFF,
    do: Enum.reduce(cf..cl, acc, &Map.put(&2, &1, w))

  defp add_range(acc, _cf, _cl, _w), do: acc

  defp deref(doc, %Reference{id: id, gen: gen}), do: ok_or_nil(Resolver.resolve(doc, {id, gen}))
  defp deref(_doc, v), do: v

  defp ok_or_nil({:ok, v}), do: v
  defp ok_or_nil(_), do: nil
end
