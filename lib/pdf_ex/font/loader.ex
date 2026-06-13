defmodule PdfEx.Font.Loader do
  @moduledoc """
  Resolves a font reference (or already-resolved font dict) into the trio the
  text engine needs: the font dict, a `PdfEx.Font.Decoder`, and (when the font
  carries usable `/Widths`) `PdfEx.Font.Metrics` — `nil` metrics otherwise.

  Single source of truth for font loading: both `Content.Interpreter` (for
  extraction/positioning) and `ContentEdit` (for re-encoding and width deltas)
  go through here, so they can never disagree about a font's encoding.
  """

  alias PdfEx.{Document, Filter, Resolver}
  alias PdfEx.COS.{Reference, Stream}
  alias PdfEx.Font.{CMap, Decoder, Metrics}

  @type loaded :: %{dict: map(), decoder: Decoder.decoder(), metrics: Metrics.t() | nil}

  @spec load(Document.t(), Reference.t() | map()) :: {:ok, loaded()} | :error
  def load(%Document{} = doc, %Reference{id: id, gen: gen}) do
    case Resolver.resolve(doc, {id, gen}) do
      {:ok, dict} when is_map(dict) and not is_struct(dict) -> load(doc, dict)
      _ -> :error
    end
  end

  def load(%Document{} = doc, dict) when is_map(dict) and not is_struct(dict) do
    decoder = Decoder.build_decoder(load_to_unicode(doc, dict), load_encoding(doc, dict))

    metrics =
      case Metrics.from_font_dict(doc, dict) do
        {:ok, m} -> m
        _ -> nil
      end

    {:ok, %{dict: dict, decoder: decoder, metrics: metrics}}
  end

  def load(_doc, _other), do: :error

  defp load_to_unicode(doc, font_dict) do
    case font_dict[:ToUnicode] do
      %Reference{id: id, gen: gen} ->
        case Resolver.resolve(doc, {id, gen}) do
          {:ok, %Stream{} = stream} -> CMap.parse(Filter.decode_lenient(stream))
          _ -> %{}
        end

      _ ->
        %{}
    end
  end

  defp load_encoding(doc, font_dict) do
    case font_dict[:Encoding] do
      %Reference{id: id, gen: gen} ->
        case Resolver.resolve(doc, {id, gen}) do
          {:ok, enc_dict} when is_map(enc_dict) -> enc_dict
          _ -> nil
        end

      enc_map when is_map(enc_map) ->
        enc_map

      _ ->
        nil
    end
  end
end
