defmodule PdfEx.Filter.FlateDecode do
  @moduledoc false

  @behaviour PdfEx.Filter.Codec

  alias PdfEx.Filter.Predictor

  @impl true
  def names, do: [:FlateDecode]

  # Hard ceiling on decompressed output to defuse decompression bombs (a few KB
  # of zeros inflate to GBs otherwise). Overridable via app env for environments
  # that legitimately handle very large streams.
  @default_max_output 200_000_000

  @impl true
  @spec decode(binary(), map() | nil) :: {:ok, binary()} | {:error, atom()}
  def decode(data, decode_parms) do
    case decompress(data) do
      {:ok, decompressed} -> apply_predictor(decompressed, decode_parms)
      {:error, _} = err -> err
    end
  end

  defp decompress(data) do
    limit = Application.get_env(:pdf_ex, :max_decompressed_bytes, @default_max_output)

    # Try a zlib-wrapped stream first, then headerless raw DEFLATE. A bomb that
    # trips the output cap is a hard error and must not fall through to a retry.
    case bounded_inflate(data, 15, limit) do
      {:error, :decompression_failed} -> bounded_inflate(data, -15, limit)
      other -> other
    end
  end

  defp bounded_inflate(data, window_bits, limit) do
    z = :zlib.open()

    try do
      :zlib.inflateInit(z, window_bits)

      case inflate_loop(z, data, [], 0, limit) do
        {:ok, iodata} ->
          # Validates the stream actually terminated (raw DEFLATE has no
          # checksum, so safeInflate alone tolerates trailing garbage).
          :zlib.inflateEnd(z)
          {:ok, IO.iodata_to_binary(iodata)}

        {:error, _} = err ->
          err
      end
    catch
      _, _ -> {:error, :decompression_failed}
    after
      :zlib.close(z)
    end
  end

  defp inflate_loop(z, input, acc, size, limit) do
    case :zlib.safeInflate(z, input) do
      {:continue, output} ->
        size = size + :erlang.iolist_size(output)

        if size > limit,
          do: {:error, :decompression_limit},
          else: inflate_loop(z, [], [acc | output], size, limit)

      {:finished, output} ->
        size = size + :erlang.iolist_size(output)
        if size > limit, do: {:error, :decompression_limit}, else: {:ok, [acc | output]}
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
