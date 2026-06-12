defmodule PdfEx.Content.Tokens do
  @moduledoc """
  Token-level operator list for content streams, with byte regions.

  An op's region is {start, stop}: start = end of the previous op (0 for the
  first), stop = just past the operator keyword. Regions tile the stream, so
  splicing one region rewrites exactly one operator and its operands —
  the patch primitive for the lazy dual-AST (no regeneration).
  """

  alias PdfEx.COS.Lexer

  # Content-stream arrays are flat in practice (TJ arrays are depth 1);
  # deeper hostile nesting is flattened rather than recursed into.
  @max_array_depth 128

  @type op :: %{
          operator: atom() | binary(),
          operands: [term()],
          region: {non_neg_integer(), non_neg_integer()}
        }

  @spec parse_ops(binary()) :: [op()]
  def parse_ops(bin) when is_binary(bin) do
    walk(bin, 0, 0, [], [])
  end

  defp walk(bin, offset, _region_start, _operands, acc) when offset >= byte_size(bin),
    do: Enum.reverse(acc)

  defp walk(bin, offset, region_start, operands, acc) do
    case Lexer.tokenize_next(bin, offset) do
      :eof ->
        Enum.reverse(acc)

      {:ok, :array_open, next} ->
        {array, after_array} = collect_array(bin, next, [], 0)
        walk(bin, after_array, region_start, [array | operands], acc)

      {:ok, {:keyword, op}, next} ->
        entry = %{operator: op, operands: Enum.reverse(operands), region: {region_start, next}}
        walk(bin, next, next, [], [entry | acc])

      {:ok, token, next} ->
        walk(bin, next, region_start, [token | operands], acc)

      {:error, _} ->
        walk(bin, offset + 1, region_start, operands, acc)
    end
  end

  defp collect_array(bin, offset, acc, depth) do
    case Lexer.tokenize_next(bin, offset) do
      {:ok, :array_close, next} ->
        {Enum.reverse(acc), next}

      {:ok, :array_open, next} when depth < @max_array_depth ->
        {nested, after_nested} = collect_array(bin, next, [], depth + 1)
        collect_array(bin, after_nested, [nested | acc], depth)

      {:ok, :array_open, next} ->
        collect_array(bin, next, acc, depth)

      {:ok, token, next} ->
        collect_array(bin, next, [token | acc], depth)

      :eof ->
        {Enum.reverse(acc), offset}

      {:error, _} ->
        {Enum.reverse(acc), offset + 1}
    end
  end
end
