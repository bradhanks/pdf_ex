defmodule PdfEx.XRef.Walker do
  @moduledoc """
  Walks the xref chain following `/Prev` pointers from newest to oldest,
  producing a merged xref map where newer entries take precedence.
  """

  alias PdfEx.COS.Lexer
  alias PdfEx.XRef.{Table, StreamParser}

  # Error reasons propagate verbatim from Table.parse / StreamParser.parse /
  # the COS parser, which emit both bare atoms and {atom, detail} tuples.
  @spec build_xref_map(binary(), non_neg_integer()) ::
          {:ok, map(), map()} | {:error, atom() | tuple()}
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
            # Not an xref stream after all: some producers write a startxref
            # that misses the classic `xref` keyword by a few bytes.
            # depth + 1: recovery must consume budget or a recovered offset
            # whose token is still bad recurses forever (fuzz-found).
            case recover_classic_offset(bin, offset) do
              {:ok, fixed} -> walk(bin, fixed, entries, current_trailer, depth + 1)
              :error -> {:error, reason}
            end
        end

      :eof ->
        {:ok, entries, current_trailer || %{}}

      _ ->
        case recover_classic_offset(bin, offset) do
          {:ok, fixed} -> walk(bin, fixed, entries, current_trailer, depth + 1)
          :error -> {:error, :invalid_xref_location}
        end
    end
  end

  @doc """
  Scans a small window backward from a mispointed startxref offset for the
  `xref` keyword (skipping matches inside `startxref`). Bounded leniency for
  producers whose offsets are off by a few bytes.
  """
  @spec recover_classic_offset(binary(), non_neg_integer()) ::
          {:ok, non_neg_integer()} | :error
  def recover_classic_offset(bin, offset) do
    window_start = max(offset - 64, 0)
    # Strictly BEFORE offset: a match at the current position would recurse
    # without progress when the token there still isn't `xref` (fuzz-found).
    window_len = min(offset - window_start, byte_size(bin) - window_start)

    if window_len <= 0 do
      :error
    else
      window = binary_part(bin, window_start, window_len)

      window
      |> scan_matches("xref")
      |> Enum.reject(fn pos ->
        pos >= 5 and binary_part(window, pos - 5, 5) == "start"
      end)
      |> List.last()
      |> case do
        nil -> :error
        pos -> {:ok, window_start + pos}
      end
    end
  end

  defp scan_matches(window, needle) do
    case :binary.matches(window, needle) do
      matches when is_list(matches) -> Enum.map(matches, fn {pos, _len} -> pos end)
    end
  end

  defp get_prev(trailer) when is_map(trailer) do
    case Map.get(trailer, :Prev) do
      n when is_integer(n) and n >= 0 -> n
      _ -> nil
    end
  end
end
