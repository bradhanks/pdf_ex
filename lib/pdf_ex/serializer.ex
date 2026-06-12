defmodule PdfEx.Serializer do
  @moduledoc "Incremental-first PDF serializer. Lossless: untouched bytes are the output's prefix."

  alias PdfEx.Document
  alias PdfEx.COS.HexString
  alias PdfEx.COS.Serializer, as: COS
  alias PdfEx.XRef.{Builder, StreamBuilder}

  @spec serialize(Document.t(), keyword()) :: binary()
  def serialize(%Document{} = doc, opts \\ []) do
    :telemetry.span([:pdf_ex, :serialize], %{dirty: map_size(doc.dirty_objects)}, fn ->
      {do_serialize(doc, opts), %{}}
    end)
  end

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
