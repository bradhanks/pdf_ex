defmodule PdfEx.Serializer do
  @moduledoc "Incremental-first PDF serializer. Lossless: untouched bytes are the output's prefix."

  alias PdfEx.{Document, Resolver}
  alias PdfEx.COS.{HexString, Reference, Stream}
  alias PdfEx.COS.Serializer, as: COS
  alias PdfEx.XRef.{Builder, StreamBuilder}

  @spec serialize(Document.t(), keyword()) :: binary()
  def serialize(%Document{} = doc, opts \\ []) do
    mode = Keyword.get(opts, :mode, :incremental)

    :telemetry.span(
      [:pdf_ex, :serialize],
      %{dirty: map_size(doc.dirty_objects), mode: mode},
      fn -> {serialize_mode(mode, doc, opts), %{}} end
    )
  end

  defp serialize_mode(:full, doc, _opts), do: full_serialize(doc)
  defp serialize_mode(_incremental, doc, opts), do: do_serialize(doc, opts)

  # fix A: nothing dirty -> original bytes verbatim.
  defp do_serialize(%Document{dirty_objects: d} = doc, _opts) when map_size(d) == 0,
    do: doc.source

  defp do_serialize(%Document{} = doc, _opts) do
    # The update body must begin on a fresh line; sources commonly end at the
    # final byte of %%EOF with no EOL. All appended offsets are computed
    # against the padded prefix.
    source =
      if String.ends_with?(doc.source, ["\n", "\r"]),
        do: doc.source,
        else: doc.source <> "\n"

    start = byte_size(source)

    {objects_bin, offsets} =
      doc.dirty_objects
      |> Enum.sort_by(fn {{id, _g}, _v} -> id end)
      |> Enum.reduce({<<>>, %{}}, fn {{id, gen} = key, entry}, {bin, omap} ->
        case entry do
          :free ->
            {bin, Map.put(omap, key, :free)}

          {:update, value} ->
            offset = start + byte_size(bin)
            obj = "#{id} #{gen} obj\n#{COS.serialize_val(value)}\nendobj\n"
            {bin <> obj, Map.put(omap, key, offset)}
        end
      end)

    # A hostile trailer can carry a non-integer /Size; treat it as absent.
    original_size =
      case doc.trailer[:Size] do
        s when is_integer(s) and s >= 0 -> s
        _ -> 0
      end

    highest_dirty_id =
      doc.dirty_objects |> Map.keys() |> Enum.map(fn {id, _g} -> id end) |> Enum.max()

    new_size = max(original_size, highest_dirty_id + 1)
    prev = doc.revision_xref_offset

    trailer =
      doc.trailer
      |> Map.take([:Root, :Info])
      |> put_id(doc.trailer[:ID])
      |> Map.put(:Size, new_size)
      |> Map.put(:Prev, prev)

    case doc.xref_style do
      :stream ->
        xref_obj_id = new_size
        xref_offset = start + byte_size(objects_bin)
        full = Map.put(offsets, {xref_obj_id, 0}, xref_offset)
        stream = StreamBuilder.build_xref_stream(full, xref_obj_id, trailer)
        obj = "#{xref_obj_id} 0 obj\n#{COS.serialize_val(stream)}\nendobj\n"
        source <> objects_bin <> obj <> "startxref\n#{xref_offset}\n%%EOF\n"

      _classic ->
        xref_offset = start + byte_size(objects_bin)
        table = Builder.build_classic_table(offsets)
        trailer_bin = "trailer\n#{COS.serialize_val(trailer)}\nstartxref\n#{xref_offset}\n%%EOF\n"
        source <> objects_bin <> table <> trailer_bin
    end
  end

  # ---------------------------------------------------------------------------
  # Full re-serialization (mode: :full) — one clean revision, NOT byte-lossless.
  # ---------------------------------------------------------------------------

  defp full_serialize(%Document{} = doc) do
    version = pdf_version(doc.source)
    header = "%PDF-#{version}\n%\xFF\xFF\xFF\xFF\n"

    live = collect_live(doc)
    remap = build_remap(live)

    {body, rev_offsets, count} =
      live
      |> Enum.with_index(1)
      |> Enum.reduce({<<>>, [], 0}, fn {{_old_ref, value}, new_id}, {bin, offs, _} ->
        rewritten = remap_value(value, remap)
        offset = byte_size(header) + byte_size(bin)
        obj = "#{new_id} 0 obj\n#{COS.serialize_val(rewritten)}\nendobj\n"
        {bin <> obj, [{{new_id, 0}, offset} | offs], new_id}
      end)

    xref_offset = byte_size(header) + byte_size(body)

    table =
      rev_offsets
      |> Map.new()
      |> Map.put({0, 65535}, :free)
      |> Builder.build_classic_table()

    trailer = full_trailer(doc, remap, count)

    header <>
      body <>
      table <> "trailer\n#{COS.serialize_val(trailer)}\nstartxref\n#{xref_offset}\n%%EOF\n"
  end

  # All live objects (xref_map ∪ dirty), resolved through the dirty overlay,
  # sorted by old id, with /ObjStm and /XRef container streams dropped.
  defp collect_live(doc) do
    (Map.keys(doc.xref_map) ++ Map.keys(doc.dirty_objects))
    |> Enum.uniq()
    |> Enum.sort_by(fn {id, _gen} -> id end)
    |> Enum.flat_map(fn ref ->
      case Resolver.resolve(doc, ref) do
        {:ok, value} -> if container?(value), do: [], else: [{ref, value}]
        _ -> []
      end
    end)
  end

  defp container?(%Stream{dictionary: d}), do: d[:Type] in [:ObjStm, :XRef]
  defp container?(_), do: false

  defp build_remap(live) do
    live
    |> Enum.with_index(1)
    |> Map.new(fn {{old_ref, _value}, new_id} -> {old_ref, %Reference{id: new_id, gen: 0}} end)
  end

  defp full_trailer(doc, remap, count) do
    %{}
    |> Map.put(:Size, count + 1)
    |> maybe_put_ref(:Root, doc.trailer[:Root], remap)
    |> maybe_put_ref(:Info, doc.trailer[:Info], remap)
    |> put_id(doc.trailer[:ID])
  end

  defp maybe_put_ref(map, key, %Reference{} = ref, remap),
    do: Map.put(map, key, remap_value(ref, remap))

  defp maybe_put_ref(map, _key, _other, _remap), do: map

  # Deep-rewrite every %Reference{} to its remapped id. Dangling refs (not in
  # the live set) pass through unchanged.
  defp remap_value(%Reference{id: id, gen: gen} = r, remap), do: Map.get(remap, {id, gen}, r)

  defp remap_value(%Stream{dictionary: d, raw_bytes: b}, remap),
    do: %Stream{dictionary: remap_value(d, remap), raw_bytes: b}

  defp remap_value(%_{} = struct, _remap), do: struct

  defp remap_value(m, remap) when is_map(m),
    do: Map.new(m, fn {k, v} -> {k, remap_value(v, remap)} end)

  defp remap_value(l, remap) when is_list(l), do: Enum.map(l, &remap_value(&1, remap))

  defp remap_value(other, _remap), do: other

  defp pdf_version(<<"%PDF-", rest::binary>>) do
    ver =
      rest
      |> :binary.bin_to_list()
      |> Enum.take_while(&(&1 in ?0..?9 or &1 == ?.))
      |> List.to_string()

    if ver == "", do: "1.7", else: ver
  end

  defp pdf_version(_), do: "1.7"

  # Re-emit /ID as hex strings — always valid regardless of the raw bytes,
  # which sidesteps the literal-vs-hex escaping ambiguity for binary IDs.
  defp put_id(trailer, [a, b]) when is_binary(a) and is_binary(b) do
    Map.put(trailer, :ID, [
      %HexString{value: Base.encode16(a)},
      %HexString{value: Base.encode16(b)}
    ])
  end

  defp put_id(trailer, _), do: trailer
end
