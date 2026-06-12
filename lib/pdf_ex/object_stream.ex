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
    # /N and /First are required; hostile values (negative, reals, refs)
    # must not become parse offsets — and must not silently default, or a
    # wrong-but-parseable object would be returned in place of an error.
    with {:ok, n} <- required_non_neg_int(stream_dict[:N]),
         {:ok, first} <- required_non_neg_int(stream_dict[:First]),
         {:ok, offsets} <- parse_header(decompressed_stream, 0, n, []) do
      case Enum.at(offsets, target_index) do
        nil ->
          {:error, :object_index_out_of_bounds}

        # rel_offset comes from untrusted header data: a negative or
        # non-integer (PDF real) value must not reach the parser as an offset.
        {_obj_num, rel_offset} when is_integer(rel_offset) and rel_offset >= 0 ->
          case Parser.parse(decompressed_stream, first + rel_offset) do
            {:ok, value, _next} -> {:ok, value}
            {:error, reason} -> {:error, reason}
          end

        _ ->
          {:error, :malformed_object_stream_header}
      end
    end
  end

  defp required_non_neg_int(n) when is_integer(n) and n >= 0, do: {:ok, n}
  defp required_non_neg_int(_), do: {:error, :malformed_object_stream}

  defp parse_header(_bin, _offset, remaining, acc) when remaining <= 0,
    do: {:ok, Enum.reverse(acc)}

  defp parse_header(bin, offset, remaining, acc) do
    with {:ok, {:number, obj_num}, next1} <- Lexer.tokenize_next(bin, offset),
         {:ok, {:number, rel_offset}, next2} <- Lexer.tokenize_next(bin, next1) do
      parse_header(bin, next2, remaining - 1, [{obj_num, rel_offset} | acc])
    else
      _ -> {:error, :malformed_object_stream_header}
    end
  end
end
