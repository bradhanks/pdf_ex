defmodule PdfEx.Filter.FlateDecode do
  @moduledoc """
  FlateDecode stream filter using Erlang's built-in zlib support.

  PDF FlateDecode uses zlib format (RFC 1950). If the initial decompression
  fails, a raw-deflate fallback (no zlib header) is attempted.
  """

  alias PdfEx.Filter.Predictor

  @spec decode(binary(), map() | nil) :: {:ok, binary()} | {:error, atom()}
  def decode(data, decode_parms) do
    case decompress(data) do
      {:ok, decompressed} -> apply_predictor(decompressed, decode_parms)
      {:error, _} = err -> err
    end
  end

  defp decompress(data) do
    try do
      {:ok, :zlib.uncompress(data)}
    catch
      _, _ -> decompress_raw(data)
    end
  end

  defp decompress_raw(data) do
    try do
      z = :zlib.open()
      :zlib.inflateInit(z, -15)
      chunks = :zlib.inflate(z, data)
      :zlib.inflateEnd(z)
      :zlib.close(z)
      {:ok, IO.iodata_to_binary(chunks)}
    catch
      _, _ -> {:error, :decompression_failed}
    end
  end

  defp apply_predictor(data, nil), do: {:ok, data}

  defp apply_predictor(data, parms) when is_map(parms) do
    predictor = Map.get(parms, :Predictor, 1)
    columns = Map.get(parms, :Columns, 1)
    colors = Map.get(parms, :Colors, 1)
    {:ok, Predictor.decode(data, predictor, columns, colors)}
  end

  defp apply_predictor(data, _), do: {:ok, data}
end
