defmodule PdfEx.Filter.Predictor do
  @moduledoc false

  import Bitwise

  @spec decode(binary(), term(), term(), term()) :: binary()
  def decode(data, predictor, _columns, _colors)
      when is_integer(predictor) and predictor <= 1,
      do: data

  def decode(data, predictor, columns, colors)
      when is_integer(predictor) and predictor >= 10 and
             is_integer(columns) and columns > 0 do
    bpp = if is_integer(colors), do: max(1, colors), else: 1
    row_bytes = columns * bpp

    if byte_size(data) < row_bytes + 1 do
      <<>>
    else
      stride = row_bytes + 1
      empty_prior = :binary.copy(<<0>>, row_bytes)
      reconstruct_rows(data, stride, bpp, row_bytes, [], empty_prior)
    end
  end

  # TIFF Predictor 2: horizontal differencing, no per-row filter byte. Each
  # sample is the difference from the same component in the previous pixel;
  # differencing resets at row boundaries. Assumes 8-bit components (the decode
  # API carries Colors but not BitsPerComponent — the same assumption the PNG
  # path makes; structural xref/object streams are always 8-bit).
  def decode(data, 2, columns, colors) when is_integer(columns) and columns > 0 do
    bpp = if is_integer(colors), do: max(1, colors), else: 1
    undiff_rows(data, columns * bpp, bpp, [])
  end

  def decode(data, _predictor, _columns, _colors), do: data

  defp undiff_rows(<<>>, _row_bytes, _bpp, acc), do: IO.iodata_to_binary(Enum.reverse(acc))

  defp undiff_rows(data, row_bytes, bpp, acc) do
    take = min(row_bytes, byte_size(data))
    <<row::binary-size(take), rest::binary>> = data
    undiff_rows(rest, row_bytes, bpp, [undiff_row(row, bpp) | acc])
  end

  defp undiff_row(row, bpp) do
    row
    |> :binary.bin_to_list()
    |> Enum.with_index()
    |> Enum.map_reduce(<<>>, fn {x, i}, acc ->
      left = if i >= bpp, do: :binary.at(acc, i - bpp), else: 0
      recon = bx(x, left)
      {recon, <<acc::binary, recon>>}
    end)
    |> elem(0)
    |> :binary.list_to_bin()
  end

  defp reconstruct_rows(data, stride, _bpp, _row_bytes, acc, _prior)
       when byte_size(data) < stride do
    IO.iodata_to_binary(Enum.reverse(acc))
  end

  defp reconstruct_rows(data, stride, bpp, row_bytes, acc, prior) do
    <<filter_type, row_payload::binary-size(row_bytes), rest::binary>> = data
    reconstructed = decode_row(filter_type, row_payload, prior, bpp)
    reconstruct_rows(rest, stride, bpp, row_bytes, [reconstructed | acc], reconstructed)
  end

  defp decode_row(0, raw, _prior, _bpp), do: raw

  defp decode_row(1, raw, _prior, bpp) do
    raw
    |> :binary.bin_to_list()
    |> Enum.with_index()
    |> Enum.map_reduce(<<>>, fn {x, i}, left_acc ->
      left =
        if i >= bpp,
          do: :binary.at(left_acc, byte_size(left_acc) - bpp),
          else: 0

      recon = bx(x, left)
      {recon, <<left_acc::binary, recon>>}
    end)
    |> elem(0)
    |> :binary.list_to_bin()
  end

  defp decode_row(2, raw, prior, _bpp) do
    raw_list = :binary.bin_to_list(raw)
    prior_list = :binary.bin_to_list(prior)

    Enum.zip(raw_list, prior_list)
    |> Enum.map(fn {r, p} -> bx(r, p) end)
    |> :binary.list_to_bin()
  end

  defp decode_row(3, raw, prior, bpp) do
    raw
    |> :binary.bin_to_list()
    |> Enum.with_index()
    |> Enum.map_reduce(<<>>, fn {x, i}, left_acc ->
      left = if i >= bpp, do: :binary.at(left_acc, byte_size(left_acc) - bpp), else: 0
      above = :binary.at(prior, i)
      recon = bx(x, div(left + above, 2))
      {recon, <<left_acc::binary, recon>>}
    end)
    |> elem(0)
    |> :binary.list_to_bin()
  end

  defp decode_row(4, raw, prior, bpp) do
    raw
    |> :binary.bin_to_list()
    |> Enum.with_index()
    |> Enum.map_reduce(<<>>, fn {x, i}, left_acc ->
      left = if i >= bpp, do: :binary.at(left_acc, byte_size(left_acc) - bpp), else: 0
      above = :binary.at(prior, i)
      above_left = if i >= bpp, do: :binary.at(prior, i - bpp), else: 0
      recon = bx(x, paeth(left, above, above_left))
      {recon, <<left_acc::binary, recon>>}
    end)
    |> elem(0)
    |> :binary.list_to_bin()
  end

  defp decode_row(_, raw, _prior, _bpp), do: raw

  defp paeth(a, b, c) do
    p = a + b - c
    pa = abs(p - a)
    pb = abs(p - b)
    pc = abs(p - c)

    cond do
      pa <= pb and pa <= pc -> a
      pb <= pc -> b
      true -> c
    end
  end

  @compile {:inline, [bx: 2]}
  defp bx(a, b), do: band(a + b, 0xFF)
end
