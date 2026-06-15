defmodule PdfEx.Resolver do
  @moduledoc false

  alias PdfEx.{Document, Filter, ObjectStream}
  alias PdfEx.COS.{Parser, Reference, Stream}

  @max_resolve_depth 32

  @spec resolve(Document.t(), Document.ref_key()) :: {:ok, any()} | {:error, any()}
  def resolve(doc, ref_key), do: do_resolve(doc, ref_key, 0)

  @doc """
  Resolves a value that may be an indirect `%Reference{}` to its target,
  returning the value directly (or `nil` if it cannot be resolved); any
  non-reference is passed through unchanged.
  """
  @spec deref(Document.t(), any()) :: any() | nil
  def deref(%Document{} = doc, %Reference{id: id, gen: gen}) do
    case resolve(doc, {id, gen}) do
      {:ok, value} -> value
      _ -> nil
    end
  end

  def deref(%Document{}, value), do: value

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

  defp maybe_resolve_length(%Stream{dictionary: dict} = stream, doc, depth) do
    case dict[:Length] do
      %PdfEx.COS.Reference{id: id, gen: gen} ->
        case do_resolve(doc, {id, gen}, depth + 1) do
          {:ok, len} when is_integer(len) and len >= 0 ->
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
