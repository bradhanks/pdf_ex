defmodule PdfEx.XRef.Bootstrap do
  @moduledoc """
  Locates the `startxref` byte offset by searching backward from the end of the file.
  PDF requires `startxref` to appear in the last 1024 bytes.
  """

  @search_window 1024

  @spec find_startxref(binary()) :: {:ok, non_neg_integer()} | {:error, atom()}
  def find_startxref(bin) do
    size = byte_size(bin)
    search_start = max(0, size - @search_window)
    window = binary_part(bin, search_start, size - search_start)

    case find_last_occurrence(window, "startxref") do
      nil ->
        {:error, :missing_startxref}

      rel_pos ->
        abs_pos = search_start + rel_pos + byte_size("startxref")
        read_integer_after_whitespace(bin, abs_pos)
    end
  end

  defp find_last_occurrence(bin, pattern) do
    pat_size = byte_size(pattern)
    bin_size = byte_size(bin)
    scan_backward(bin, bin_size - pat_size, pat_size, pattern)
  end

  defp scan_backward(_bin, pos, _pat_size, _pattern) when pos < 0, do: nil

  defp scan_backward(bin, pos, pat_size, pattern) do
    if binary_part(bin, pos, pat_size) == pattern do
      pos
    else
      scan_backward(bin, pos - 1, pat_size, pattern)
    end
  end

  defp read_integer_after_whitespace(bin, offset) do
    trimmed = skip_whitespace(bin, offset)
    read_digits(bin, trimmed, 0, false)
  end

  defp skip_whitespace(bin, offset) when offset >= byte_size(bin), do: offset

  defp skip_whitespace(bin, offset) do
    <<char>> = binary_part(bin, offset, 1)
    if char in [?\s, ?\t, ?\r, ?\n], do: skip_whitespace(bin, offset + 1), else: offset
  end

  defp read_digits(bin, offset, acc, found) when offset >= byte_size(bin) do
    if found, do: {:ok, acc}, else: {:error, :invalid_startxref}
  end

  defp read_digits(bin, offset, acc, found) do
    <<char>> = binary_part(bin, offset, 1)

    if char >= ?0 and char <= ?9 do
      read_digits(bin, offset + 1, acc * 10 + (char - ?0), true)
    else
      if found, do: {:ok, acc}, else: {:error, :invalid_startxref}
    end
  end
end
