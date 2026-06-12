defmodule PdfEx.XRef.Table do
  @moduledoc """
  Parses traditional (pre-1.5) cross-reference tables.

  Format:
      xref
      <first_id> <count>
      <20-byte entries>
      ...
      trailer
      << dict >>
  """

  alias PdfEx.COS.{Lexer, Parser}

  # 10-digit offset + SP + 5-digit gen + SP + type char = 18 bytes. The spec
  # mandates a 2-byte EOL after this (20 bytes total), but real-world
  # producers emit a bare LF (19 bytes) — we consume the EOL leniently.
  @entry_fixed 18

  @spec parse(binary(), non_neg_integer()) ::
          {:ok, map(), map(), non_neg_integer()} | {:error, PdfEx.COS.Parser.error_reason()}
  def parse(bin, offset) do
    with {:ok, {:keyword, :xref}, next1} <- Lexer.tokenize_next(bin, offset),
         {:ok, entries, trailer_offset} <- parse_sections(bin, next1, %{}),
         {:ok, {:keyword, :trailer}, next_t} <- Lexer.tokenize_next(bin, trailer_offset),
         {:ok, trailer, next_after_trailer} <- Parser.parse(bin, next_t) do
      {:ok, entries, trailer, next_after_trailer}
    else
      _ -> {:error, :malformed_xref_table}
    end
  end

  defp parse_sections(bin, offset, entries) do
    case Lexer.tokenize_next(bin, offset) do
      {:ok, {:keyword, :trailer}, _} ->
        {:ok, entries, offset}

      {:ok, {:number, first_id}, next1} when is_integer(first_id) ->
        case Lexer.tokenize_next(bin, next1) do
          {:ok, {:number, count}, next2} when is_integer(count) ->
            entry_start = advance_past_eol(bin, next2)
            {section, after_section} = read_entries(bin, entry_start, first_id, count, %{})
            parse_sections(bin, after_section, Map.merge(entries, section))

          _ ->
            {:error, :malformed_xref_section_header}
        end

      _ ->
        {:ok, entries, offset}
    end
  end

  # Advance past whatever end-of-line comes after the section header line
  defp advance_past_eol(bin, offset) when offset >= byte_size(bin), do: offset

  defp advance_past_eol(bin, offset) do
    <<char>> = binary_part(bin, offset, 1)

    cond do
      char == ?\n ->
        offset + 1

      char == ?\r ->
        if offset + 1 < byte_size(bin) and binary_part(bin, offset + 1, 1) == <<?\n>>,
          do: offset + 2,
          else: offset + 1

      char in [?\s, ?\t] ->
        advance_past_eol(bin, offset + 1)

      true ->
        offset
    end
  end

  defp read_entries(_bin, offset, _first_id, 0, acc), do: {acc, offset}

  defp read_entries(bin, offset, id, remaining, acc) do
    if offset + @entry_fixed > byte_size(bin) do
      {acc, offset}
    else
      <<obj_offset_str::binary-size(10), _sp1, gen_str::binary-size(5), _sp2, type>> =
        binary_part(bin, offset, @entry_fixed)

      with {obj_offset, ""} <- Integer.parse(obj_offset_str),
           {gen, ""} <- Integer.parse(gen_str) do
        entry =
          case type do
            ?n -> {:resolved, obj_offset}
            ?f -> :free
            _ -> :free
          end

        read_entries(
          bin,
          advance_past_eol(bin, offset + @entry_fixed),
          id + 1,
          remaining - 1,
          Map.put(acc, {id, gen}, entry)
        )
      else
        # Not a well-formed entry — stop here; parse_sections/trailer
        # handling will surface the malformation as a tagged error.
        _ -> {acc, offset}
      end
    end
  end
end
