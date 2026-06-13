defmodule PdfEx.Font.Metrics do
  @moduledoc """
  Per-font horizontal metrics from `/Widths` + `/FirstChar`, with
  `/MissingWidth` (from `/FontDescriptor`) for codes outside the range.

  `/Widths` are glyph-space units (1000 per em); `advance_of/3` returns the
  text-space advance for a character code at a given font size. With no usable
  `/Widths`, callers pass `nil` metrics and `advance_of/3` returns the legacy
  `font_size * 0.6` heuristic.
  """

  alias PdfEx.{Document, Error, Resolver}
  alias PdfEx.COS.Reference

  @heuristic_ratio 0.6

  @type t :: %__MODULE__{
          widths: %{non_neg_integer() => number()},
          first_char: non_neg_integer(),
          missing_width: number()
        }

  defstruct widths: %{}, first_char: 0, missing_width: 0

  @spec from_font_dict(Document.t(), map()) :: {:ok, t()} | {:error, Error.t()}
  def from_font_dict(%Document{} = doc, font_dict)
      when is_map(font_dict) and not is_struct(font_dict) do
    build(deref(doc, font_dict[:FirstChar]), deref(doc, font_dict[:Widths]), doc, font_dict)
  end

  def from_font_dict(_doc, _font_dict), do: {:error, Error.new(:no_font_widths)}

  defp build(first, widths, doc, font_dict) when is_integer(first) and is_list(widths) do
    width_map =
      widths
      |> Enum.with_index()
      |> Enum.reduce(%{}, fn
        {w, i}, acc when is_number(w) -> Map.put(acc, first + i, w)
        _entry, acc -> acc
      end)

    {:ok,
     %__MODULE__{
       widths: width_map,
       first_char: first,
       missing_width: missing_width(doc, font_dict)
     }}
  end

  defp build(_first, _widths, _doc, _font_dict), do: {:error, Error.new(:no_font_widths)}

  @spec advance_of(t() | nil, non_neg_integer(), number()) :: float()
  def advance_of(nil, _code, font_size), do: font_size * @heuristic_ratio

  def advance_of(%__MODULE__{} = m, code, font_size) do
    glyph_space = Map.get(m.widths, code, m.missing_width)
    glyph_space / 1000.0 * font_size
  end

  defp missing_width(doc, font_dict), do: descriptor_width(deref(doc, font_dict[:FontDescriptor]))

  defp descriptor_width(desc) when is_map(desc) and not is_struct(desc),
    do: width_value(desc[:MissingWidth])

  defp descriptor_width(_), do: 0

  defp width_value(w) when is_number(w), do: w
  defp width_value(_), do: 0

  defp deref(doc, %Reference{id: id, gen: gen}), do: ok_or_nil(Resolver.resolve(doc, {id, gen}))
  defp deref(_doc, v), do: v

  defp ok_or_nil({:ok, v}), do: v
  defp ok_or_nil(_), do: nil
end
