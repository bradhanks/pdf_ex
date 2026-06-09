defmodule PdfEx.Glyphs do
  @moduledoc """
  Lazy glyph projection: builds `doc.glyphs` (per page-object ref) and
  `doc.uid_index` ("p_<page_obj_id>_g_<seq>" -> {:glyph, contents_ref,
  show_op_index, glyph_index}).

  UIDs key on the page OBJECT id, so structural edits (Phase 2) never
  renumber surviving pages' glyphs. Only the first /Contents stream of a
  page is indexed in Phase 3 (documented limitation).
  """

  alias PdfEx.{Document, Error, Resolver}
  alias PdfEx.Content.Interpreter
  alias PdfEx.COS.{Reference, Stream}
  alias PdfEx.Filter.FlateDecode

  @spec index(Document.t()) :: {:ok, Document.t()} | {:error, Error.t()}
  def index(%Document{glyphs: g, uid_index: u} = doc) when g != nil and u != nil, do: {:ok, doc}

  def index(%Document{} = doc) do
    case PdfEx.pages(doc) do
      {:ok, pages} ->
        {glyphs, uid_index} =
          Enum.reduce(pages, {%{}, %{}}, fn page, {gacc, uacc} ->
            index_page(doc, page, gacc, uacc)
          end)

        {:ok, %{doc | glyphs: glyphs, uid_index: uid_index}}

      {:error, reason} ->
        {:error, Error.new(:cannot_index_glyphs, inspect(reason))}
    end
  end

  defp index_page(doc, page, gacc, uacc) do
    {page_id, _gen} = page.id

    case first_contents_ref(page) do
      nil ->
        {gacc, uacc}

      contents_ref ->
        case content_bytes(doc, contents_ref) do
          {:ok, bytes} ->
            %{glyphs: raw} = Interpreter.interpret_with_glyphs(bytes, doc, page.resources)

            glyphs =
              raw
              |> Enum.with_index()
              |> Enum.map(fn {g, seq} -> %{g | id: "p_#{page_id}_g_#{seq}"} end)

            uids =
              Map.new(glyphs, fn g ->
                {g.id, {:glyph, contents_ref, g.show_op_index, g.glyph_index}}
              end)

            {Map.put(gacc, page.id, glyphs), Map.merge(uacc, uids)}

          _ ->
            {gacc, uacc}
        end
    end
  end

  defp first_contents_ref(page) do
    case page.contents do
      [%Reference{id: id, gen: gen} | _] -> {id, gen}
      _ -> nil
    end
  end

  @doc "Raw (decompressed) bytes of a content stream object."
  @spec content_bytes(Document.t(), Document.ref_key()) :: {:ok, binary()} | {:error, any()}
  def content_bytes(doc, ref) do
    case Resolver.resolve(doc, ref) do
      {:ok, %Stream{dictionary: dict, raw_bytes: bytes}} ->
        case dict[:Filter] || dict[:F] do
          :FlateDecode ->
            case FlateDecode.decode(bytes, dict[:DecodeParms] || dict[:DP]) do
              {:ok, data} -> {:ok, data}
              _ -> {:ok, bytes}
            end

          nil ->
            {:ok, bytes}

          _ ->
            {:ok, bytes}
        end

      {:ok, _} ->
        {:error, :not_a_stream}

      {:error, reason} ->
        {:error, reason}
    end
  end
end
