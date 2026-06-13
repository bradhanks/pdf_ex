defmodule PdfEx.Font.CIDMetrics do
  @moduledoc """
  CID font horizontal metrics from a descendant CIDFont's `/W` array + `/DW`
  default. `/W` is a sequence of either `c [w1 w2 …]` (consecutive CIDs from c)
  or `c_first c_last w` (uniform width over the range). Glyph-space units
  (1000/em); `advance_of/3` scales to text space.
  """

  alias PdfEx.{Document, Error, Resolver}
  alias PdfEx.COS.Reference

  @type t :: %__MODULE__{widths: %{non_neg_integer() => number()}, default_width: number()}
  defstruct widths: %{}, default_width: 1000

  @spec from_descendant(Document.t(), map()) :: {:ok, t()} | {:error, Error.t()}
  def from_descendant(%Document{} = doc, dict) when is_map(dict) and not is_struct(dict) do
    w = deref(doc, dict[:W])

    dw =
      case deref(doc, dict[:DW]) do
        n when is_number(n) -> n
        _ -> 1000
      end

    widths = if is_list(w), do: parse_w(w, %{}), else: %{}
    {:ok, %__MODULE__{widths: widths, default_width: dw}}
  end

  def from_descendant(_doc, _dict), do: {:error, Error.new(:no_cid_widths)}

  @spec advance_of(t() | nil, non_neg_integer(), number()) :: float()
  def advance_of(nil, _cid, font_size), do: font_size * 1.0

  def advance_of(%__MODULE__{} = m, cid, font_size),
    do: Map.get(m.widths, cid, m.default_width) / 1000.0 * font_size

  # c [w1 w2 ...] -> CIDs c, c+1, ... get the listed widths
  defp parse_w([c, list | rest], acc) when is_integer(c) and is_list(list) do
    acc =
      list
      |> Enum.with_index()
      |> Enum.reduce(acc, fn {w, i}, a -> if is_number(w), do: Map.put(a, c + i, w), else: a end)

    parse_w(rest, acc)
  end

  # c_first c_last w -> uniform width over the inclusive range
  defp parse_w([cf, cl, w | rest], acc)
       when is_integer(cf) and is_integer(cl) and is_number(w) do
    acc =
      if cl >= cf and cl - cf <= 0xFFFF,
        do: Enum.reduce(cf..cl, acc, &Map.put(&2, &1, w)),
        else: acc

    parse_w(rest, acc)
  end

  defp parse_w(_other, acc), do: acc

  defp deref(doc, %Reference{id: id, gen: gen}) do
    case Resolver.resolve(doc, {id, gen}) do
      {:ok, v} -> v
      _ -> nil
    end
  end

  defp deref(_doc, v), do: v
end
