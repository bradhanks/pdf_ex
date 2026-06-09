defmodule PdfEx.Editor do
  @moduledoc """
  Structural page operations: delete, insert, reorder.

  Pure functions: each operation returns a new `%Document{}` whose
  `dirty_objects` carries only page-tree deltas; export is
  `PdfEx.Serializer.serialize/2`.

  Reads go through `PdfEx.Resolver`, which overlays `dirty_objects`, so
  operations compose: edit, then edit the edited document again.
  """

  alias PdfEx.{Document, Error, PageTree, Resolver}
  alias PdfEx.COS.Reference

  @spec delete_page(Document.t(), pos_integer()) :: {:ok, Document.t()} | {:error, Error.t()}
  def delete_page(%Document{} = doc, index) when is_integer(index) and index >= 1 do
    with {:ok, entries} <- walk(doc),
         :ok <- in_range(index, length(entries)),
         :ok <- not_last(entries) do
      %{ref: page_ref, ancestors: [parent_ref | higher]} = Enum.at(entries, index - 1)
      {:ok, parent} = Resolver.resolve(doc, parent_ref)

      old_kids = parent[:Kids] || []
      new_kids = Enum.reject(old_kids, &same_ref?(&1, page_ref))

      new_parent =
        parent
        |> Map.put(:Kids, new_kids)
        |> Map.put(:Count, count_of(parent, old_kids) - 1)

      dirty =
        doc.dirty_objects
        |> Map.put(parent_ref, {:update, new_parent})
        |> bump_counts(doc, higher, -1)
        |> Map.put(page_ref, :free)

      {:ok, %{doc | dirty_objects: dirty}}
    end
  end

  def delete_page(%Document{}, _index), do: {:error, Error.new(:page_index_out_of_range)}

  # ---------------------------------------------------------------------------
  # Private
  # ---------------------------------------------------------------------------

  defp walk(doc) do
    case PageTree.walk_refs(doc) do
      {:ok, entries} -> {:ok, entries}
      {:error, reason} -> {:error, Error.new(reason)}
    end
  end

  defp in_range(index, count) when index <= count, do: :ok
  defp in_range(_, _), do: {:error, Error.new(:page_index_out_of_range)}

  defp not_last([_only]), do: {:error, Error.new(:cannot_delete_last_page)}
  defp not_last(_), do: :ok

  defp count_of(node, kids), do: node[:Count] || length(kids)

  # Adjust /Count on every higher ancestor, reading through both the
  # in-progress dirty accumulator and the document's existing overlay.
  defp bump_counts(dirty, doc, refs, delta) do
    Enum.reduce(refs, dirty, fn ref, acc ->
      node =
        case Map.get(acc, ref) do
          {:update, value} ->
            value

          _ ->
            {:ok, value} = Resolver.resolve(doc, ref)
            value
        end

      Map.put(acc, ref, {:update, Map.update(node, :Count, delta, &(&1 + delta))})
    end)
  end

  defp same_ref?(%Reference{id: id, gen: gen}, {id, gen}), do: true
  defp same_ref?(_, _), do: false
end
