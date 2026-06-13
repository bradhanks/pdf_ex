defmodule PdfEx.Font.TrueType do
  @moduledoc """
  Minimal TrueType (sfnt) reader for subsetting: table directory, `head`
  (loca format), `maxp` (numGlyphs), `loca` offsets, per-glyph `glyf` bytes,
  and composite-glyph component closure. No outline interpretation.
  """

  import Bitwise

  # Composite component flags (ISO 32000 / OpenType `glyf`).
  @arg_words 0x0001
  @we_have_scale 0x0008
  @more_components 0x0020
  @x_y_scale 0x0040
  @two_by_two 0x0080

  @spec parse(binary()) :: {:ok, map()} | {:error, atom()}
  def parse(<<0x4F54544F::32, _::binary>>), do: {:error, :not_truetype}

  def parse(<<sfnt::32, num::16, _sr::16, _es::16, _rs::16, rest::binary>> = font)
      when sfnt in [0x00010000, 0x74727565] and num > 0 do
    with {:ok, dir} <- read_dir(rest, num, %{}),
         tables when is_map(tables) <- slice_tables(font, dir),
         %{"head" => head, "maxp" => maxp, "loca" => loca_b, "glyf" => glyf} <- tables do
      loc_format = if byte_size(head) >= 52, do: int16_at(head, 50), else: 1
      num_glyphs = if byte_size(maxp) >= 6, do: uint16_at(maxp, 4), else: 0
      loca = parse_loca(loca_b, num_glyphs, loc_format)

      {:ok,
       %{num_glyphs: num_glyphs, loc_format: loc_format, loca: loca, glyf: glyf, tables: tables}}
    else
      m when is_map(m) -> {:error, :malformed_font}
      {:error, _} = e -> e
      _ -> {:error, :malformed_font}
    end
  end

  def parse(_), do: {:error, :unsupported_font}

  @spec glyph_bytes(map(), non_neg_integer()) :: binary()
  def glyph_bytes(%{loca: loca, glyf: glyf}, id) do
    case {Enum.at(loca, id), Enum.at(loca, id + 1)} do
      {s, e} when is_integer(s) and is_integer(e) and e > s and e <= byte_size(glyf) ->
        binary_part(glyf, s, e - s)

      _ ->
        ""
    end
  end

  @spec closure(map(), [non_neg_integer()]) :: MapSet.t()
  def closure(p, ids), do: grow(p, MapSet.new(ids), ids)

  defp grow(_p, seen, []), do: seen

  defp grow(p, seen, [id | rest]) do
    fresh = p |> glyph_bytes(id) |> components() |> Enum.reject(&MapSet.member?(seen, &1))
    grow(p, Enum.reduce(fresh, seen, &MapSet.put(&2, &1)), fresh ++ rest)
  end

  # numberOfContours < 0 => composite; walk the component records for glyph ids.
  defp components(<<nc::signed-16, _bbox::binary-size(8), comp::binary>>) when nc < 0,
    do: walk(comp, [])

  defp components(_), do: []

  defp walk(<<flags::16, glyph_index::16, rest::binary>>, acc) do
    skip = arg_size(flags) + scale_size(flags)

    case rest do
      <<_::binary-size(skip), more::binary>> -> continue(flags, more, [glyph_index | acc])
      _ -> [glyph_index | acc]
    end
  end

  defp walk(_, acc), do: acc

  defp continue(flags, more, acc) when (flags &&& @more_components) != 0, do: walk(more, acc)
  defp continue(_flags, _more, acc), do: acc

  defp arg_size(flags) when (flags &&& @arg_words) != 0, do: 4
  defp arg_size(_flags), do: 2

  defp scale_size(flags) when (flags &&& @two_by_two) != 0, do: 8
  defp scale_size(flags) when (flags &&& @x_y_scale) != 0, do: 4
  defp scale_size(flags) when (flags &&& @we_have_scale) != 0, do: 2
  defp scale_size(_flags), do: 0

  defp read_dir(_rest, 0, acc), do: {:ok, acc}

  defp read_dir(<<tag::binary-size(4), _csum::32, off::32, len::32, rest::binary>>, n, acc),
    do: read_dir(rest, n - 1, Map.put(acc, tag, {off, len}))

  defp read_dir(_, _, _), do: {:error, :malformed_font}

  defp slice_tables(font, dir) do
    Enum.reduce_while(dir, %{}, fn {tag, {off, len}}, acc ->
      if off + len <= byte_size(font),
        do: {:cont, Map.put(acc, tag, binary_part(font, off, len))},
        else: {:halt, {:error, :malformed_font}}
    end)
  end

  defp parse_loca(b, num_glyphs, 0),
    do: for(<<o::16 <- b>>, do: o * 2) |> Enum.take(num_glyphs + 1)

  defp parse_loca(b, num_glyphs, _long),
    do: for(<<o::32 <- b>>, do: o) |> Enum.take(num_glyphs + 1)

  defp int16_at(b, off), do: (fn <<_::binary-size(off), v::signed-16, _::binary>> -> v end).(b)
  defp uint16_at(b, off), do: (fn <<_::binary-size(off), v::16, _::binary>> -> v end).(b)
end
