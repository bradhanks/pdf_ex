defmodule PdfEx.XRef.Walker do
  @moduledoc """
  Walks the xref chain following `/Prev` pointers from newest to oldest,
  producing a merged xref map where newer entries take precedence.
  """

  alias PdfEx.COS.Lexer
  alias PdfEx.XRef.{Table, StreamParser}

  @spec build_xref_map(binary(), non_neg_integer()) ::
          {:ok, map(), map()} | {:error, atom()}
  def build_xref_map(bin, startxref_offset) do
    walk(bin, startxref_offset, %{}, nil, 0)
  end

  @max_depth 64

  defp walk(_bin, nil, entries, trailer, _depth), do: {:ok, entries, trailer || %{}}

  defp walk(_bin, _offset, _entries, _trailer, depth) when depth > @max_depth do
    {:error, :circular_xref}
  end

  defp walk(bin, offset, entries, current_trailer, depth) do
    case Lexer.tokenize_next(bin, offset) do
      {:ok, {:keyword, :xref}, _} ->
        case Table.parse(bin, offset) do
          {:ok, new_entries, trailer, _next} ->
            # We walk newest -> oldest, so entries already collected are newer
            # and must win over this (older) revision's entries.
            merged = Map.merge(new_entries, entries)
            final_trailer = current_trailer || trailer
            prev = get_prev(trailer)
            walk(bin, prev, merged, final_trailer, depth + 1)

          {:error, reason} ->
            {:error, reason}
        end

      {:ok, {:number, _}, _} ->
        # Indirect object header — must be a cross-reference stream (PDF 1.5+)
        case StreamParser.parse(bin, offset) do
          {:ok, new_entries, trailer} ->
            merged = Map.merge(new_entries, entries)
            final_trailer = current_trailer || trailer
            prev = get_prev(trailer)
            walk(bin, prev, merged, final_trailer, depth + 1)

          {:error, reason} ->
            {:error, reason}
        end

      :eof ->
        {:ok, entries, current_trailer || %{}}

      _ ->
        {:error, :invalid_xref_location}
    end
  end

  defp get_prev(trailer) when is_map(trailer) do
    case Map.get(trailer, :Prev) do
      n when is_integer(n) and n >= 0 -> n
      _ -> nil
    end
  end

  defp get_prev(_), do: nil
end
