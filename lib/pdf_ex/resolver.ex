defmodule PdfEx.Resolver do
  @moduledoc """
  Lazily resolves indirect PDF objects using the document's xref map.

  Pending edits win: a `dirty_objects` entry overlays the parsed object, so
  resolution always reflects the document *as edited* (`{:update, v}` returns
  `v`; `:free` is a `{:free_object, ref}` error).

  Results are NOT cached back into the document struct (it's immutable).
  Callers that need caching should maintain their own cache.
  """

  alias PdfEx.{Document, Filter, ObjectStream}
  alias PdfEx.COS.{Parser, Stream}

  @max_resolve_depth 32

  @spec resolve(Document.t(), Document.ref_key()) :: {:ok, any()} | {:error, any()}
  def resolve(doc, ref_key), do: do_resolve(doc, ref_key, 0)

  defp do_resolve(_doc, _ref_key, depth) when depth > @max_resolve_depth do
    {:error, :circular_reference}
  end

  defp do_resolve(doc, ref_key, depth) do
    case Map.get(doc.dirty_objects, ref_key) do
      {:update, value} ->
        {:ok, value}

      :free ->
        {:error, {:free_object, ref_key}}

      nil ->
        case Map.get(doc.object_cache, ref_key) do
          nil -> load(doc, ref_key, depth)
          cached -> {:ok, cached}
        end
    end
  end

  defp load(doc, ref_key, depth) do
    case Map.get(doc.xref_map, ref_key) do
      nil ->
        {:error, {:object_not_found, ref_key}}

      :free ->
        {:error, {:free_object, ref_key}}

      {:resolved, offset} ->
        load_from_offset(doc, ref_key, offset, depth)

      {:compressed, stream_id, index} ->
        load_from_stream(doc, stream_id, index, depth)
    end
  end

  defp load_from_offset(doc, {_id, _gen}, offset, depth) do
    case Parser.parse_indirect_object(doc.source, offset) do
      {:ok, {_obj_num, _gen_num, value}, _next} ->
        {:ok, maybe_resolve_length(value, doc, depth)}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp load_from_stream(doc, stream_id, index, depth) do
    with {:ok, stream_obj} <- do_resolve(doc, {stream_id, 0}, depth + 1),
         %Stream{} = stream <- stream_obj,
         {:ok, decompressed} <- Filter.decode(stream),
         {:ok, value} <- ObjectStream.unpack_object(decompressed, index, stream.dictionary) do
      {:ok, value}
    else
      {:error, reason} -> {:error, reason}
      non_stream -> {:error, {:expected_stream, non_stream}}
    end
  end

  # If a stream's /Length is an indirect reference, resolve it now.
  # The caller's depth carries through: a /Length cycle must trip
  # @max_resolve_depth, not restart the counter.
  defp maybe_resolve_length(%Stream{dictionary: dict} = stream, doc, depth) do
    case dict[:Length] do
      %PdfEx.COS.Reference{id: id, gen: gen} ->
        case do_resolve(doc, {id, gen}, depth + 1) do
          {:ok, len} when is_integer(len) ->
            resolved_dict = Map.put(dict, :Length, len)

            raw =
              if len <= byte_size(stream.raw_bytes),
                do: binary_part(stream.raw_bytes, 0, len),
                else: stream.raw_bytes

            %Stream{stream | dictionary: resolved_dict, raw_bytes: :binary.copy(raw)}

          _ ->
            stream
        end

      _ ->
        stream
    end
  end

  defp maybe_resolve_length(value, _doc, _depth), do: value
end
