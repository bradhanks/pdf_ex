defmodule PdfEx.Content.Layout do
  @moduledoc """
  Column-aware reading-order layout engine.

  Clusters TextFragments into rows by Y position, detects horizontal column
  gaps, and reconstructs text in top-to-bottom, left-to-right reading order.
  Full-width spans (headers, captions) are separated from multi-column zones.
  """

  alias PdfEx.Content.Interpreter.TextFragment

  @spec reconstruct([TextFragment.t()]) :: String.t()
  def reconstruct([]), do: ""

  def reconstruct(fragments) do
    page_bounds = compute_page_bounds(fragments)

    fragments
    |> Enum.sort_by(& &1.y, :desc)
    |> cluster_into_rows()
    |> Enum.map(&split_row_into_spans/1)
    |> reconstruct_with_columns(page_bounds)
  end

  # ---------------------------------------------------------------------------
  # Page bound estimation
  # ---------------------------------------------------------------------------

  defp compute_page_bounds(fragments) do
    xs = Enum.map(fragments, & &1.x)
    widths = Enum.map(fragments, &(&1.x + &1.width))
    min_x = Enum.min(xs, fn -> 0.0 end)
    max_x = Enum.max(widths, fn -> 612.0 end)
    {min_x, max_x - min_x}
  end

  # ---------------------------------------------------------------------------
  # Row clustering (Y-band grouping)
  # ---------------------------------------------------------------------------

  defp cluster_into_rows(sorted_fragments) do
    sorted_fragments
    |> Enum.chunk_while(
      [],
      fn frag, acc ->
        case acc do
          [] ->
            {:cont, [frag]}

          [ref | _] = current_row ->
            tolerance = max(ref.font_size, frag.font_size) * 0.4

            if abs(ref.y - frag.y) <= tolerance do
              {:cont, [frag | current_row]}
            else
              {:cont, Enum.reverse(current_row), [frag]}
            end
        end
      end,
      fn
        [] -> {:cont, []}
        current_row -> {:cont, Enum.reverse(current_row), []}
      end
    )
  end

  # ---------------------------------------------------------------------------
  # Span splitting (column gap detection within a row)
  # ---------------------------------------------------------------------------

  defp split_row_into_spans(row_fragments) do
    sorted = Enum.sort_by(row_fragments, & &1.x)
    avg_font = avg_font_size(sorted)
    gap_threshold = avg_font * 3.5

    sorted
    |> Enum.chunk_while(
      [],
      fn frag, acc ->
        case acc do
          [] ->
            {:cont, [frag]}

          [prev | _] = current_span ->
            prev_right = prev.x + prev.width
            gap = frag.x - prev_right

            if gap >= gap_threshold do
              {:cont, Enum.reverse(current_span), [frag]}
            else
              {:cont, [frag | current_span]}
            end
        end
      end,
      fn
        [] -> {:cont, []}
        span -> {:cont, Enum.reverse(span), []}
      end
    )
  end

  defp avg_font_size([]), do: 12.0

  defp avg_font_size(frags) do
    Enum.sum(Enum.map(frags, & &1.font_size)) / length(frags)
  end

  # ---------------------------------------------------------------------------
  # Column zone reconstruction
  # ---------------------------------------------------------------------------

  defp reconstruct_with_columns(rows_of_spans, {min_x, page_width}) do
    midpoint = min_x + page_width * 0.5
    full_width_threshold = page_width * 0.65

    classified =
      Enum.flat_map(rows_of_spans, fn spans ->
        Enum.map(spans, fn span ->
          span_width = span_width(span)
          is_full_width = span_width >= full_width_threshold
          {span, is_full_width}
        end)
      end)

    zones = chunk_vertical_zones(classified)

    zones
    |> Enum.map(fn zone ->
      case zone do
        {:full_width, span} ->
          span_text(span)

        {:column_zone, spans} ->
          process_column_zone(spans, midpoint)
      end
    end)
    |> Enum.reject(&(&1 == ""))
    |> Enum.join("\n")
  end

  defp span_width([]), do: 0.0

  defp span_width(span) do
    last = List.last(span)
    first = List.first(span)
    last.x + last.width - first.x
  end

  defp span_text(span) do
    span
    |> Enum.map_join(" ", & &1.text)
    |> String.trim()
  end

  # ---------------------------------------------------------------------------
  # Vertical zone chunking (full-width vs column zones)
  # ---------------------------------------------------------------------------

  defp chunk_vertical_zones(classified_spans) do
    classified_spans
    |> Enum.reduce([], fn
      {span, true}, acc ->
        [{:full_width, span} | acc]

      {span, false}, [{:column_zone, spans} | rest] ->
        [{:column_zone, [span | spans]} | rest]

      {span, false}, acc ->
        [{:column_zone, [span]} | acc]
    end)
    |> Enum.reverse()
    |> Enum.map(fn
      {:column_zone, spans} -> {:column_zone, Enum.reverse(spans)}
      other -> other
    end)
  end

  defp process_column_zone(spans, midpoint) do
    left_spans =
      Enum.filter(spans, fn span ->
        x = List.first(span).x
        x < midpoint
      end)

    right_spans =
      Enum.filter(spans, fn span ->
        x = List.first(span).x
        x >= midpoint
      end)

    left_text = Enum.map_join(left_spans, "\n", &span_text/1)
    right_text = Enum.map_join(right_spans, "\n", &span_text/1)

    cond do
      left_text == "" -> right_text
      right_text == "" -> left_text
      true -> left_text <> "\n" <> right_text
    end
  end
end
