defmodule PdfEx.PageTree do
  @moduledoc """
  Walks the PDF page tree, collecting leaf /Page nodes with inherited attributes.

  Page inheritance: MediaBox, Resources, Rotate, CropBox cascade from /Pages nodes
  to their children. Leaf nodes can override any inherited value.

  A depth counter limits recursion to `@max_depth` so adversarially-crafted
  circular /Pages trees don't blow the stack.
  """

  alias PdfEx.{Document, Resolver}
  alias PdfEx.COS.Reference

  defmodule Page do
    @moduledoc "Represents a single resolved PDF page."
    @type t :: %__MODULE__{
            id: any(),
            resources: map(),
            mediabox: list(number()),
            rotate: integer(),
            contents: list()
          }
    defstruct [:id, :resources, :mediabox, :rotate, :contents]
  end

  # Spec-conforming page trees rarely exceed 5–10 levels; 64 stops pathological
  # inputs without affecting any real document.
  @max_depth 64

  @spec walk_pages(Document.t()) :: {:ok, [Page.t()]} | {:error, any()}
  def walk_pages(%Document{} = doc) do
    root_ref = doc.trailer[:Root]

    with %Reference{id: id, gen: gen} <- root_ref,
         {:ok, catalog} <- Resolver.resolve(doc, {id, gen}),
         %Reference{id: pid, gen: pgen} <- catalog[:Pages],
         {:ok, pages_root} <- Resolver.resolve(doc, {pid, pgen}) do
      pages = walk_node(doc, pages_root, %{id: {pid, pgen}}, %{}, 0)
      {:ok, pages}
    else
      _ -> {:error, :cannot_walk_page_tree}
    end
  end

  defp walk_node(_doc, _node, _ref, _inherited, depth) when depth >= @max_depth do
    []
  end

  defp walk_node(doc, node, _ref, inherited, depth) when is_map(node) do
    inherited = update_inherited(node, inherited)

    case node[:Type] do
      :Pages ->
        kids = node[:Kids] || []

        Enum.flat_map(kids, fn kid_ref ->
          case kid_ref do
            %Reference{id: id, gen: gen} ->
              case Resolver.resolve(doc, {id, gen}) do
                {:ok, kid_node} ->
                  walk_node(doc, kid_node, %{id: {id, gen}}, inherited, depth + 1)

                _ ->
                  []
              end

            _ ->
              []
          end
        end)

      :Page ->
        mediabox = node[:MediaBox] || inherited[:mediabox] || [0, 0, 612, 792]
        resources = node[:Resources] || inherited[:resources] || %{}
        rotate = node[:Rotate] || inherited[:rotate] || 0
        contents = extract_contents(node[:Contents])

        page = %Page{
          id: inherited[:id],
          resources: resources,
          mediabox: mediabox,
          rotate: rotate,
          contents: contents
        }

        [page]

      _ ->
        []
    end
  end

  defp walk_node(_doc, _node, _ref, _inherited, _depth), do: []

  defp update_inherited(node, inherited) do
    inherited
    |> maybe_put(:mediabox, node[:MediaBox])
    |> maybe_put(:resources, node[:Resources])
    |> maybe_put(:rotate, node[:Rotate])
    |> maybe_put(:cropbox, node[:CropBox])
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  defp extract_contents(nil), do: []
  defp extract_contents(%Reference{} = ref), do: [ref]
  defp extract_contents(list) when is_list(list), do: list
  defp extract_contents(_), do: []
end
