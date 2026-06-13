defmodule PdfEx.ContentEdit do
  @moduledoc """
  Run-level text replacement (Tier 2, phase T2.1).

  `replace_text/3` swaps the entire string of the show op (`Tj`/`TJ`)
  containing a glyph UID. It is a token-span patch over
  `PdfEx.Content.Tokens.parse_ops/1` regions — the untouched remainder of the
  stream is never regenerated — and marks only the `/Contents` object dirty.

  Width compensation (spec D5): `Td`/`TD`/`Tm`/`T*`/`'`/`"` all reset the text
  matrix from the line matrix, so a follower positioned by any of them does
  NOT drift when this run's advance changes and is never touched. Only a
  *directly consecutive* show op inherits the drift; in that case the width
  delta is folded into a trailing `TJ` kern INSIDE the edited op, restoring the
  post-run text matrix so every downstream byte stays identical.

  Single-byte fonts only. Composite (CID/Type0) fonts are rejected.
  """

  alias PdfEx.{Document, Error, Glyphs, PageTree, Resolver}
  alias PdfEx.Content.Tokens
  alias PdfEx.COS.{PdfString, Reference, Stream}
  alias PdfEx.Font.{CIDMetrics, Decoder, Loader, Metrics}

  # Show ops the interpreter counts in show_op_index (matches Interpreter).
  @show_ops [:Tj, :TJ, :"'", :"\""]
  # Patchable show ops (', " deferred to a later phase).
  @patchable [:Tj, :TJ]
  # Operators that, when reached first after the edited op, decide drift: a
  # pure show op drifts; anything that resets the line matrix (or ends the
  # block) does not.
  @drift_followers [:Tj, :TJ]
  @line_reset [:Td, :TD, :Tm, :"T*", :"'", :"\"", :ET]
  @barriers @drift_followers ++ @line_reset

  @spec replace_text(Document.t(), binary(), String.t()) ::
          {:ok, Document.t()} | {:error, Error.t()}
  def replace_text(%Document{} = doc, uid, new_text) when is_binary(new_text) do
    with {:ok, ctx} <- locate(doc, uid) do
      current_text = Decoder.decode(run_bytes(ctx.target), ctx.decoder)

      if new_text == current_text do
        # No textual change: leave dirty_objects untouched (fix A short-circuit).
        {:ok, ctx.indexed}
      else
        do_replace(ctx, new_text)
      end
    end
  end

  @doc "Decoded text of the run (show op) addressed by `uid`."
  @spec run_text(Document.t(), binary()) :: {:ok, String.t()} | {:error, Error.t()}
  def run_text(%Document{} = doc, uid) do
    with {:ok, ctx} <- locate(doc, uid) do
      {:ok, Decoder.decode(run_bytes(ctx.target), ctx.decoder)}
    end
  end

  @doc """
  Deletes the single grapheme addressed by `uid` from its run, via a run-level
  replace (inherits T2.1 encoding, CID guard, and width compensation).
  """
  @spec delete_glyph(Document.t(), binary()) :: {:ok, Document.t()} | {:error, Error.t()}
  def delete_glyph(%Document{} = doc, uid) do
    with {:ok, ctx} <- locate(doc, uid),
         {:glyph, _ref, _op, glyph_idx} <- ctx.indexed.uid_index[uid] do
      run = Decoder.decode(run_bytes(ctx.target), ctx.decoder)
      shortened = run |> String.graphemes() |> List.delete_at(glyph_idx) |> Enum.join()
      replace_text(ctx.indexed, uid, shortened)
    else
      {:error, _} = err -> err
      _ -> {:error, Error.new(:unknown_uid)}
    end
  end

  # ---------------------------------------------------------------------------
  # Replacement
  # ---------------------------------------------------------------------------

  # Resolves a uid into everything an edit needs, validating all guards once.
  defp locate(doc, uid) do
    with {:ok, indexed} <- Glyphs.index(doc),
         {:ok, contents_ref, op_index, glyph} <- lookup(indexed, uid),
         {:ok, loaded} <- font_for(indexed, contents_ref, glyph),
         :ok <- guard_editable(loaded),
         {:ok, %Stream{dictionary: dict} = stream} <- resolve_stream(indexed, contents_ref),
         :ok <- ensure_uncompressed(dict),
         ops = Tokens.parse_ops(stream.raw_bytes),
         {:ok, target, target_pos} <- find_show_op(ops, op_index),
         :ok <- guard_patchable(target) do
      {:ok,
       %{
         indexed: indexed,
         contents_ref: contents_ref,
         dict: dict,
         stream: stream,
         ops: ops,
         target: target,
         target_pos: target_pos,
         decoder: loaded.decoder,
         enc: strategy(loaded),
         font_size: glyph.font_size
       }}
    end
  end

  defp strategy(%{cid: true} = loaded),
    do: %{kind: :cid, decoder: loaded.decoder, metrics: loaded.cid_metrics}

  defp strategy(loaded),
    do: %{kind: :single_byte, decoder: loaded.decoder, metrics: loaded.metrics}

  defp do_replace(ctx, new_text) do
    case encode(ctx.enc, new_text) do
      {:error, reason} ->
        {:error, Error.new(reason)}

      {:ok, new_bytes} ->
        old_advance = run_advance(ctx.enc, ctx.target, ctx.font_size)
        new_advance = advance_sum(ctx.enc, new_bytes, ctx.font_size)
        delta = new_advance - old_advance

        token = emit_token(ctx.enc, new_bytes)

        replacement =
          build_replacement(ctx.target, ctx.ops, ctx.target_pos, token, delta, ctx.font_size)

        bytes = ctx.stream.raw_bytes
        {start, stop} = ctx.target.region

        new_stream_bytes =
          binary_part(bytes, 0, start) <>
            " " <> replacement <> binary_part(bytes, stop, byte_size(bytes) - stop)

        new_stream = %Stream{
          dictionary: Map.put(ctx.dict, :Length, byte_size(new_stream_bytes)),
          raw_bytes: new_stream_bytes
        }

        dirty = Map.put(ctx.indexed.dirty_objects, ctx.contents_ref, {:update, new_stream})
        {:ok, Document.commit_dirty(ctx.indexed, dirty)}
    end
  end

  # `[<token> K] TJ` when a consecutive show op would drift; else the minimal
  # form matching the source op. `token` is the already-wrapped string operand
  # (`(literal)` or `<hex>`). K (glyph-space kern) subtracts exactly the advance
  # delta, restoring the post-run text matrix.
  defp build_replacement(target, ops, target_pos, token, delta, font_size) do
    if delta != 0.0 and font_size != 0.0 and drift_follower?(ops, target_pos) do
      k = delta * 1000.0 / font_size
      "[" <> token <> " " <> fmt_num(k) <> "] TJ"
    else
      case target.operator do
        :Tj -> token <> " Tj"
        :TJ -> "[" <> token <> "] TJ"
      end
    end
  end

  # Encoding strategy ---------------------------------------------------------

  defp encode(%{kind: :cid, decoder: d}, text), do: Decoder.encode_cid(d, text)
  defp encode(%{decoder: d}, text), do: Decoder.encode(d, text)

  defp emit_token(%{kind: :cid}, bytes), do: "<" <> Base.encode16(bytes) <> ">"
  defp emit_token(_single, bytes), do: "(" <> PdfString.escape(bytes) <> ")"

  defp advance_sum(%{kind: :cid, metrics: m}, bytes, fs) do
    for(<<code::16 <- bytes>>, do: code)
    |> Enum.reduce(0.0, fn cid, acc -> acc + CIDMetrics.advance_of(m, cid, fs) end)
  end

  defp advance_sum(%{metrics: m}, bytes, fs) do
    bytes
    |> :binary.bin_to_list()
    |> Enum.reduce(0.0, fn code, acc -> acc + Metrics.advance_of(m, code, fs) end)
  end

  defp drift_follower?(ops, target_pos) do
    ops
    |> Enum.drop(target_pos + 1)
    |> Enum.find(fn op -> op.operator in @barriers end)
    |> case do
      %{operator: op} when op in @drift_followers -> true
      _ -> false
    end
  end

  # ---------------------------------------------------------------------------
  # Advance math
  # ---------------------------------------------------------------------------

  defp run_advance(enc, %{operator: :Tj, operands: [{t, s}]}, fs)
       when t in [:literal_string, :hex_string],
       do: advance_sum(enc, s, fs)

  defp run_advance(enc, %{operator: :TJ, operands: [arr]}, fs) when is_list(arr) do
    Enum.reduce(arr, 0.0, fn
      {t, s}, acc when t in [:literal_string, :hex_string] -> acc + advance_sum(enc, s, fs)
      {:number, kern}, acc -> acc + -kern / 1000.0 * fs
      _, acc -> acc
    end)
  end

  defp run_advance(_enc, _op, _fs), do: 0.0

  # ---------------------------------------------------------------------------
  # Lookup / resolution
  # ---------------------------------------------------------------------------

  defp lookup(doc, uid) do
    case doc.uid_index[uid] do
      {:glyph, contents_ref, op_index, _glyph_idx} ->
        glyph = doc.glyphs |> Map.values() |> List.flatten() |> Enum.find(&(&1.id == uid))

        if glyph,
          do: {:ok, contents_ref, op_index, glyph},
          else: {:error, Error.new(:unknown_uid)}

      _ ->
        {:error, Error.new(:unknown_uid)}
    end
  end

  # Find the page owning this /Contents, then load the font keyed by the
  # glyph's font_ref from that page's resources.
  defp font_for(doc, contents_ref, glyph) do
    with {:ok, pages} <- PageTree.walk_pages(doc),
         page when not is_nil(page) <-
           Enum.find(pages, fn p -> first_contents_ref(p) == contents_ref end),
         font_map when is_map(font_map) <- resolve_font_map(doc, page.resources),
         font_ref when not is_nil(font_ref) <- font_map[glyph.font_ref],
         {:ok, loaded} <- Loader.load(doc, font_ref) do
      {:ok, loaded}
    else
      _ -> {:error, Error.new(:unknown_uid)}
    end
  end

  defp first_contents_ref(page) do
    case page.contents do
      [%Reference{id: id, gen: gen} | _] -> {id, gen}
      _ -> nil
    end
  end

  defp resolve_font_map(doc, resources) when is_map(resources) and not is_struct(resources) do
    case resources[:Font] do
      %Reference{id: id, gen: gen} ->
        case Resolver.resolve(doc, {id, gen}) do
          {:ok, m} when is_map(m) and not is_struct(m) -> m
          _ -> nil
        end

      m when is_map(m) and not is_struct(m) ->
        m

      _ ->
        nil
    end
  end

  defp resolve_font_map(_doc, _resources), do: nil

  defp resolve_stream(doc, ref) do
    case Resolver.resolve(doc, ref) do
      {:ok, %Stream{} = s} -> {:ok, s}
      _ -> {:error, Error.new(:contents_not_a_stream)}
    end
  end

  # ---------------------------------------------------------------------------
  # Guards
  # ---------------------------------------------------------------------------

  defp guard_editable(%{cid: true}), do: :ok

  defp guard_editable(%{dict: %{Subtype: :Type0}}),
    do: {:error, Error.new(:cid_editing_unsupported)}

  defp guard_editable(%{decoder: decoder}), do: refuse_two_byte(two_byte_decoder?(decoder))

  defp refuse_two_byte(true), do: {:error, Error.new(:cid_editing_unsupported)}
  defp refuse_two_byte(false), do: :ok

  defp two_byte_decoder?(%{to_unicode: tu}) when is_map(tu),
    do: tu != %{} and Enum.any?(Map.keys(tu), &(&1 > 255))

  defp two_byte_decoder?(_), do: false

  defp ensure_uncompressed(dict) do
    if dict[:Filter] || dict[:F],
      do: {:error, Error.new(:unsupported_filter, "T2.1 patches uncompressed streams only")},
      else: :ok
  end

  defp find_show_op(ops, op_index) do
    shows =
      ops
      |> Enum.with_index()
      |> Enum.filter(fn {op, _i} -> op.operator in @show_ops end)

    case Enum.at(shows, op_index) do
      nil -> {:error, Error.new(:unknown_uid)}
      {op, pos} -> {:ok, op, pos}
    end
  end

  defp guard_patchable(%{operator: op}) when op in @patchable, do: :ok
  defp guard_patchable(_), do: {:error, Error.new(:unpatchable_show_op)}

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  defp run_bytes(%{operator: :Tj, operands: [{t, s}]}) when t in [:literal_string, :hex_string],
    do: s

  defp run_bytes(%{operator: :TJ, operands: [arr]}) when is_list(arr) do
    arr
    |> Enum.filter(fn
      {t, _} when t in [:literal_string, :hex_string] -> true
      _ -> false
    end)
    |> Enum.map_join("", fn {_t, s} -> s end)
  end

  defp run_bytes(_op), do: ""

  # Fixed-point number formatting; never scientific notation (mirrors
  # PdfEx.Convert.fmt_num — both emit operands into content streams).
  defp fmt_num(n) do
    rounded = Float.round(n / 1.0, 6)

    if rounded == Float.round(rounded),
      do: Integer.to_string(trunc(rounded)),
      else: :erlang.float_to_binary(rounded, [:compact, decimals: 6])
  end
end
