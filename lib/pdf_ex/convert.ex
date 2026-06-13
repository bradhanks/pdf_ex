defmodule PdfEx.Convert do
  @moduledoc """
  Projections of the document IDM. Phase 3: visual HTML — one absolutely
  positioned `<span data-uid=...>` per glyph; `y_html = mediabox_height -
  y_pdf - font_size`. Semantic mode is Tier 2.
  """

  alias PdfEx.{Document, Error, Glyphs, PageTree, Resolver}
  alias PdfEx.Content.Tokens
  alias PdfEx.COS.Stream

  @positioning_ops [:Td, :TD, :Tm]
  @show_ops [:Tj, :TJ, :"'", :"\""]

  @spec to_html(Document.t(), keyword()) :: {:ok, binary()} | {:error, Error.t()}
  def to_html(%Document{} = doc, opts \\ []) do
    case Keyword.get(opts, :mode, :visual) do
      :visual -> visual_html(doc)
      :semantic -> semantic_html(doc)
      _ -> {:error, Error.new(:unsupported_mode)}
    end
  end

  @doc """
  Moves the span containing `uid` so that glyph lands at the given x/y.

  Token-span patch: rewrites only the nearest preceding Td/TD/Tm operands in
  the content stream (no regeneration); marks only that /Contents object
  dirty. Equal-position mutations are no-ops (dirty_objects untouched).
  """
  @spec apply_visual_mutation(Document.t(), binary(), %{x: number(), y: number()}) ::
          {:ok, Document.t()} | {:error, Error.t()}
  def apply_visual_mutation(%Document{} = doc, uid, %{x: new_x, y: new_y}) do
    with {:ok, indexed} <- Glyphs.index(doc),
         {:ok, contents_ref, op_index, glyph} <- lookup(indexed, uid) do
      dx = new_x / 1.0 - glyph.x
      dy = new_y / 1.0 - glyph.y

      if dx == 0.0 and dy == 0.0 do
        {:ok, indexed}
      else
        patch_position(indexed, contents_ref, op_index, dx, dy)
      end
    end
  end

  defp lookup(doc, uid) do
    case doc.uid_index[uid] do
      {:glyph, contents_ref, op_index, _glyph_idx} ->
        glyph = doc.glyphs |> Map.values() |> List.flatten() |> Enum.find(&(&1.id == uid))
        {:ok, contents_ref, op_index, glyph}

      _ ->
        {:error, Error.new(:unknown_uid)}
    end
  end

  defp patch_position(doc, contents_ref, op_index, dx, dy) do
    with {:ok, %Stream{dictionary: dict} = stream} <- resolve_stream(doc, contents_ref),
         :ok <- ensure_uncompressed(dict),
         {:ok, pos_op} <- find_positioning_op(Tokens.parse_ops(stream.raw_bytes), op_index) do
      bytes = stream.raw_bytes
      {start, stop} = pos_op.region
      replacement = " " <> render_patched(pos_op, dx, dy)

      new_bytes =
        binary_part(bytes, 0, start) <>
          replacement <> binary_part(bytes, stop, byte_size(bytes) - stop)

      new_stream = %Stream{
        dictionary: Map.put(dict, :Length, byte_size(new_bytes)),
        raw_bytes: new_bytes
      }

      dirty = Map.put(doc.dirty_objects, contents_ref, {:update, new_stream})
      {:ok, Document.commit_dirty(doc, dirty)}
    end
  end

  defp resolve_stream(doc, ref) do
    case Resolver.resolve(doc, ref) do
      {:ok, %Stream{} = s} -> {:ok, s}
      _ -> {:error, Error.new(:contents_not_a_stream)}
    end
  end

  defp ensure_uncompressed(dict) do
    if dict[:Filter] || dict[:F],
      do: {:error, Error.new(:unsupported_filter, "Phase 3 patches uncompressed streams only")},
      else: :ok
  end

  # The Nth show op's position comes from the nearest preceding Td/TD/Tm.
  defp find_positioning_op(ops, show_op_index) do
    show_positions =
      ops
      |> Enum.with_index()
      |> Enum.filter(fn {op, _i} -> op.operator in @show_ops end)

    case Enum.at(show_positions, show_op_index) do
      nil ->
        {:error, Error.new(:unknown_uid)}

      {_show_op, ops_idx} ->
        ops
        |> Enum.take(ops_idx)
        |> Enum.reverse()
        |> Enum.find(&(&1.operator in @positioning_ops))
        |> case do
          nil ->
            {:error, Error.new(:unpatchable, "no Td/TD/Tm precedes this span")}

          pos_op ->
            # Operand shape comes straight from the untrusted content stream;
            # render_patched pattern-matches it, so reject bad arity here.
            if valid_positioning_operands?(pos_op),
              do: {:ok, pos_op},
              else: {:error, Error.new(:unpatchable, "malformed positioning operands")}
        end
    end
  end

  defp valid_positioning_operands?(%{operator: op, operands: [{:number, _}, {:number, _}]})
       when op in [:Td, :TD],
       do: true

  defp valid_positioning_operands?(%{operator: :Tm, operands: operands}),
    do: length(operands) == 6 and Enum.all?(operands, &match?({:number, _}, &1))

  defp valid_positioning_operands?(_), do: false

  defp render_patched(%{operator: op, operands: operands}, dx, dy) when op in [:Td, :TD] do
    [{:number, tx}, {:number, ty}] = operands
    "#{fmt_num(tx + dx)} #{fmt_num(ty + dy)} #{op}"
  end

  defp render_patched(%{operator: :Tm, operands: operands}, dx, dy) do
    [{:number, a}, {:number, b}, {:number, c}, {:number, d}, {:number, e}, {:number, f}] =
      operands

    # Delta applies to the translation components only (documented limitation
    # for scaled/rotated matrices).
    Enum.map_join([a, b, c, d, e + dx, f + dy], " ", &fmt_num/1) <> " Tm"
  end

  defp fmt_num(n) do
    rounded = Float.round(n / 1.0, 6)

    if rounded == Float.round(rounded),
      do: Integer.to_string(trunc(rounded)),
      else: PdfEx.COS.Serializer.serialize_val(rounded)
  end

  defp visual_html(doc) do
    with {:ok, indexed} <- Glyphs.index(doc),
         {:ok, pages} <- PageTree.walk_pages(indexed) do
      body =
        Enum.map_join(pages, "\n", fn page ->
          height = mediabox_height(page.mediabox)
          glyphs = indexed.glyphs[page.id] || []

          spans =
            Enum.map_join(glyphs, "\n", fn g ->
              top = height - g.y - g.font_size

              ~s(<span data-uid="#{g.id}" style="position:absolute;) <>
                ~s(left:#{fmt(g.x)}px;top:#{fmt(top)}px;font-size:#{fmt(g.font_size)}px">) <>
                escape(g.char) <> "</span>"
            end)

          ~s(<div class="pdf-page" style="position:relative;) <>
            ~s(width:#{fmt(mediabox_width(page.mediabox))}px;height:#{fmt(height)}px">\n) <>
            spans <> "\n</div>"
        end)

      {:ok, "<!DOCTYPE html>\n<html><body>\n" <> body <> "\n</body></html>"}
    else
      {:error, %Error{} = e} -> {:error, e}
      {:error, reason} when is_atom(reason) -> {:error, Error.new(reason)}
    end
  end

  # ---------------------------------------------------------------------------
  # Semantic mode (§5.2)
  # ---------------------------------------------------------------------------

  defp semantic_html(doc) do
    with {:ok, indexed} <- Glyphs.index(doc),
         {:ok, pages} <- PageTree.walk_pages(indexed) do
      body =
        Enum.map_join(pages, "\n", fn page ->
          glyphs = indexed.glyphs[page.id] || []
          ~s(<div class="pdf-page">\n) <> page_blocks(glyphs) <> "\n</div>"
        end)

      {:ok, "<!DOCTYPE html>\n<html><body>\n" <> body <> "\n</body></html>"}
    else
      {:error, %Error{} = e} -> {:error, e}
      {:error, reason} when is_atom(reason) -> {:error, Error.new(reason)}
    end
  end

  defp page_blocks([]), do: ""

  defp page_blocks(glyphs) do
    median = median_font_size(glyphs)

    glyphs
    |> cluster_rows()
    |> Enum.map_join("\n", &row_block(&1, median))
  end

  # y-band clustering, mirrors Layout: sort top-to-bottom, group within tolerance.
  defp cluster_rows(glyphs) do
    glyphs
    |> Enum.sort_by(& &1.y, :desc)
    |> Enum.chunk_while(
      [],
      fn g, acc ->
        case acc do
          [] ->
            {:cont, [g]}

          [ref | _] = row ->
            tol = max(ref.font_size, g.font_size) * 0.4

            if abs(ref.y - g.y) <= tol,
              do: {:cont, [g | row]},
              else: {:cont, Enum.reverse(row), [g]}
        end
      end,
      fn
        [] -> {:cont, []}
        row -> {:cont, Enum.reverse(row), []}
      end
    )
  end

  defp row_block(row, median) do
    ordered = Enum.sort_by(row, & &1.x)
    runs = group_runs(ordered)
    text = Enum.map_join(runs, " ", fn run -> Enum.map_join(run, "", & &1.char) end)
    uids = Enum.map_join(ordered, " ", & &1.id)
    max_fs = ordered |> Enum.map(& &1.font_size) |> Enum.max(fn -> median end)
    tag = classify(text, max_fs, median)

    ~s(<#{tag} data-uids="#{uids}">#{escape(text)}</#{tag}>)
  end

  # Group glyphs by show_op_index, ordered by first (min-x) appearance.
  defp group_runs(ordered) do
    ordered
    |> Enum.group_by(& &1.show_op_index)
    |> Enum.sort_by(fn {_op, gs} -> gs |> Enum.map(& &1.x) |> Enum.min() end)
    |> Enum.map(fn {_op, gs} -> Enum.sort_by(gs, & &1.x) end)
  end

  defp classify(text, max_fs, median) do
    cond do
      median > 0 and max_fs >= median * 1.6 -> "h1"
      median > 0 and max_fs >= median * 1.3 -> "h2"
      Regex.match?(~r/^(\x{2022}|\x{00B7}|[-*]|\d+[.)])\s/u, String.trim_leading(text)) -> "li"
      true -> "p"
    end
  end

  defp median_font_size([]), do: 12.0

  defp median_font_size(glyphs) do
    sorted = glyphs |> Enum.map(& &1.font_size) |> Enum.sort()
    Enum.at(sorted, div(length(sorted), 2))
  end

  defp mediabox_height([_x0, y0, _x1, y1]), do: y1 - y0
  defp mediabox_height(_), do: 792

  defp mediabox_width([x0, _y0, x1, _y1]), do: x1 - x0
  defp mediabox_width(_), do: 612

  defp fmt(n) when is_integer(n), do: Integer.to_string(n)

  # fmt_num never emits scientific notation; Float.to_string does.
  defp fmt(n) when is_float(n), do: fmt_num(n)

  defp escape(text) do
    text
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
  end
end
