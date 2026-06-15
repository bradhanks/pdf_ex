defmodule PdfEx.XRef.Walker do
  @moduledoc false

  alias PdfEx.COS.Lexer
  alias PdfEx.XRef.{Table, StreamParser}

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
            # Hybrid-reference files (ISO 32000 §7.5.8.4) carry /XRefStm in the
            # classic trailer, pointing at a compressed xref stream that holds
            # entries (incl. object-stream members) the classic table marks
            # free. As a PDF 1.5+ reader the stream is authoritative, so its
            # entries win over the same-revision classic table.
            this_rev = merge_xref_stm(bin, trailer, new_entries)
            merged = Map.merge(this_rev, entries)
            final_trailer = current_trailer || trailer
            prev = get_prev(trailer)
            walk(bin, prev, merged, final_trailer, depth + 1)

          {:error, reason} ->
            {:error, reason}
        end

      {:ok, {:number, _}, _} ->
        case StreamParser.parse(bin, offset) do
          {:ok, new_entries, trailer} ->
            merged = Map.merge(new_entries, entries)
            final_trailer = current_trailer || trailer
            prev = get_prev(trailer)
            walk(bin, prev, merged, final_trailer, depth + 1)

          {:error, reason} ->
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

  # Folds a classic trailer's /XRefStm cross-reference stream over the classic
  # entries (stream wins). A missing or unparseable /XRefStm leaves the classic
  # entries untouched — never an error.
  defp merge_xref_stm(bin, trailer, classic_entries) do
    case Map.get(trailer, :XRefStm) do
      offset when is_integer(offset) and offset >= 0 ->
        case StreamParser.parse(bin, offset) do
          {:ok, stm_entries, _dict} -> Map.merge(classic_entries, stm_entries)
          _ -> classic_entries
        end

      _ ->
        classic_entries
    end
  end
end
