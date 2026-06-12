defmodule PdfEx.XRef.Builder do
  @moduledoc "Builds a classic incremental xref table: contiguity-grouped subsections, type-f free entries."

  @type ref_key :: {pos_integer(), non_neg_integer()}

  @spec build_classic_table(%{ref_key() => non_neg_integer() | :free}) :: binary()
  def build_classic_table(offsets) when map_size(offsets) == 0, do: ""

  def build_classic_table(offsets) do
    sorted = Enum.sort_by(offsets, fn {{id, _gen}, _v} -> id end)
    subsections = chunk_contiguous(sorted, [])
    "xref\n" <> Enum.map_join(subsections, "", &render_subsection/1)
  end

  defp render_subsection(chunk) do
    {{first_id, _}, _} = hd(chunk)
    header = "#{first_id} #{length(chunk)}\n"
    header <> Enum.map_join(chunk, "", &render_entry/1)
  end

  # Gen 65535 marks an object never to be reused (§7.5.4): clamp, don't grow.
  defp render_entry({{_id, gen}, :free}), do: entry_line(0, min(gen + 1, 65535), "f")

  defp render_entry({{_id, gen}, offset}) when is_integer(offset),
    do: entry_line(offset, gen, "n")

  defp entry_line(offset, gen, type) do
    o = String.pad_leading(Integer.to_string(offset), 10, "0")
    g = String.pad_leading(Integer.to_string(gen), 5, "0")
    o <> " " <> g <> " " <> type <> " \n"
  end

  # Chunks accumulate newest-first so extending a run and reading its previous
  # entry are both O(1); everything is re-reversed once at the end.
  defp chunk_contiguous([], acc),
    do: acc |> Enum.map(&Enum.reverse/1) |> Enum.reverse()

  defp chunk_contiguous([h | t], []), do: chunk_contiguous(t, [[h]])

  defp chunk_contiguous([h | t], [[{{prev_id, prev_gen}, _} | _] = current | rest]) do
    {{id, gen}, _} = h

    if id == prev_id + 1 and gen == prev_gen do
      chunk_contiguous(t, [[h | current] | rest])
    else
      chunk_contiguous(t, [[h], current | rest])
    end
  end
end
