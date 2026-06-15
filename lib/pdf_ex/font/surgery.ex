defmodule PdfEx.Font.Surgery do
  @moduledoc """
  TrueType font surgery (Tier 3, T3.4). `subset_truetype/2` produces a smaller
  valid sfnt that retains a glyph set (+ composite dependencies) and empties all
  other outlines. Glyph ids are preserved (cmap/hmtx untouched). CFF/`OTTO` is
  refused. Not wired into PDF embedding (a separate integration layer).
  """

  import Bitwise
  alias PdfEx.Font.TrueType

  @adjustment_magic 0xB1B0AFBA

  @spec subset_truetype(binary(), [non_neg_integer()]) :: {:ok, binary()} | {:error, atom()}
  def subset_truetype(font, keep_ids) when is_binary(font) and is_list(keep_ids) do
    with {:ok, p} <- TrueType.parse(font),
         :ok <- check_head(p) do
      keep = TrueType.closure(p, keep_ids)
      {glyf, offsets} = rebuild_glyf(p, keep)
      {loca, loc_format} = build_loca(offsets)

      tables =
        p.tables
        |> Map.put("glyf", glyf)
        |> Map.put("loca", loca)
        |> Map.update!("head", fn h -> h |> put_loc_format(loc_format) |> zero_adjustment() end)

      {:ok, emit(tables)}
    end
  end

  @doc "True if the font's head.checkSumAdjustment matches a fresh whole-font checksum."
  @spec valid_checksum?(binary()) :: boolean()
  def valid_checksum?(font) do
    with {:ok, _} <- TrueType.parse(font),
         {head_off, _} when is_integer(head_off) and head_off + 12 <= byte_size(font) <-
           table_location(font, "head") do
      stored = uint32_at(font, head_off + 8)
      expected = @adjustment_magic - checksum(patch32(font, head_off + 8, 0)) &&& 0xFFFFFFFF
      stored == expected
    else
      _ -> false
    end
  end

  # The head table must carry indexToLocFormat (offset 50, 2 bytes) and
  # checkSumAdjustment (offset 8, 4 bytes) for surgery to rewrite them.
  defp check_head(%{tables: %{"head" => head}}) when byte_size(head) >= 52, do: :ok
  defp check_head(_), do: {:error, :malformed_font}

  defp rebuild_glyf(p, keep) do
    {chunks, offsets, _} =
      Enum.reduce(0..(p.num_glyphs - 1), {[], [0], 0}, fn id, {cs, offs, pos} ->
        bytes =
          if MapSet.member?(keep, id), do: pad_even(TrueType.glyph_bytes(p, id)), else: <<>>

        pos2 = pos + byte_size(bytes)
        {[bytes | cs], [pos2 | offs], pos2}
      end)

    {chunks |> Enum.reverse() |> IO.iodata_to_binary(), Enum.reverse(offsets)}
  end

  defp build_loca(offsets) do
    if Enum.all?(offsets, &(rem(&1, 2) == 0)) and Enum.max(offsets) < 0x20000 do
      {for(o <- offsets, into: <<>>, do: <<div(o, 2)::16>>), 0}
    else
      {for(o <- offsets, into: <<>>, do: <<o::32>>), 1}
    end
  end

  defp put_loc_format(head, fmt) do
    <<pre::binary-size(50), _::signed-16, rest::binary>> = head
    <<pre::binary, fmt::signed-16, rest::binary>>
  end

  defp zero_adjustment(head) do
    <<pre::binary-size(8), _::32, rest::binary>> = head
    <<pre::binary, 0::32, rest::binary>>
  end

  defp emit(tables) do
    ordered = Enum.sort_by(tables, &elem(&1, 0))
    n = length(ordered)
    dir_size = 12 + 16 * n

    {entries, blob, _} =
      Enum.reduce(ordered, {[], <<>>, dir_size}, fn {tag, bytes}, {es, acc, off} ->
        padded = pad4(bytes)
        entry = <<tag::binary-size(4), checksum(padded)::32, off::32, byte_size(bytes)::32>>
        {[entry | es], acc <> padded, off + byte_size(padded)}
      end)

    {sr, exp, rs} = search_params(n)
    offset_table = <<0x00010000::32, n::16, sr::16, exp::16, rs::16>>
    font = offset_table <> IO.iodata_to_binary(Enum.reverse(entries)) <> blob

    {head_off, _} = table_location(font, "head")
    adjustment = @adjustment_magic - checksum(font) &&& 0xFFFFFFFF
    patch32(font, head_off + 8, adjustment)
  end

  defp table_location(font, want) do
    <<_::96, dir::binary>> = font
    n = uint16_at(font, 4)

    Enum.reduce_while(0..(n - 1), nil, fn i, _ ->
      <<_::binary-size(i * 16), tag::binary-size(4), _csum::32, off::32, len::32, _::binary>> =
        dir

      if tag == want, do: {:halt, {off, len}}, else: {:cont, nil}
    end)
  end

  defp checksum(bin) do
    for(<<word::32 <- pad4(bin)>>, reduce: 0, do: (acc -> acc + word)) &&& 0xFFFFFFFF
  end

  defp search_params(n) do
    exp = trunc(:math.log2(n))
    sr = bsl(1, exp) * 16
    {sr, exp, n * 16 - sr}
  end

  defp patch32(bin, off, val) do
    <<pre::binary-size(off), _::32, rest::binary>> = bin
    <<pre::binary, val::32, rest::binary>>
  end

  defp uint32_at(b, off), do: (fn <<_::binary-size(off), v::32, _::binary>> -> v end).(b)
  defp uint16_at(b, off), do: (fn <<_::binary-size(off), v::16, _::binary>> -> v end).(b)
  defp pad_even(b), do: if(rem(byte_size(b), 2) == 1, do: b <> <<0>>, else: b)
  defp pad4(b), do: b <> :binary.copy(<<0>>, rem(4 - rem(byte_size(b), 4), 4))
end
