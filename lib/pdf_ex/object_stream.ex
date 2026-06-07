defmodule PdfEx.ObjectStream do
  @moduledoc """
  Decapsulates objects stored inside compressed object streams (/ObjStm).

  An ObjStm contains a header of N pairs `[obj_num, rel_offset]` followed by
  the actual object data starting at the `/First` byte offset.
  `target_index` is the 0-based sequential position within the stream
  (as stored in the xref entry's third field).
  """

  alias PdfEx.COS.{Lexer, Parser}

  @spec unpack_object(binary(), non_neg_integer(), map()) :: {:ok, any()} | {:error, atom()}
  def unpack_object(decompressed_stream, target_index, stream_dict) do
    n = stream_dict[:N] || 0
    first = stream_dict[:First] || 0

    with {:ok, offsets} <- parse_header(decompressed_stream, 0, n, []) do
      case Enum.at(offsets, target_index) do
        nil ->
          {:error, :object_index_out_of_bounds}

        {_obj_num, rel_offset} ->
          case Parser.parse(decompressed_stream, first + rel_offset) do
            {:ok, value, _next} -> {:ok, value}
            {:error, reason} -> {:error, reason}
          end
      end
    end
  end

  defp parse_header(_bin, _offset, 0, acc), do: {:ok, Enum.reverse(acc)}

  defp parse_header(bin, offset, remaining, acc) do
    with {:ok, {:number, obj_num}, next1} <- Lexer.tokenize_next(bin, offset),
         {:ok, {:number, rel_offset}, next2} <- Lexer.tokenize_next(bin, next1) do
      parse_header(bin, next2, remaining - 1, [{obj_num, rel_offset} | acc])
    else
      _ -> {:error, :malformed_object_stream_header}
    end
  end
end
