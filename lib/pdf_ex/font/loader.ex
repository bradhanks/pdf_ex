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
  alias PdfEx.Font.{CIDMetrics, CMap, Decoder, Metrics}

  @type loaded :: %{
          dict: map(),
          decoder: Decoder.decoder(),
          metrics: Metrics.t() | nil,
          cid_metrics: CIDMetrics.t() | nil,
          cid: boolean()
        }

  @spec load(Document.t(), Reference.t() | map()) :: {:ok, loaded()} | :error
  def load(%Document{} = doc, %Reference{id: id, gen: gen}) do
    case Resolver.resolve(doc, {id, gen}) do
      {:ok, dict} when is_map(dict) and not is_struct(dict) -> load(doc, dict)
      _ -> :error
    end
  end

  def load(%Document{} = doc, dict) when is_map(dict) and not is_struct(dict) do
    to_unicode = load_to_unicode(doc, dict)
    encoding = load_encoding(doc, dict)
    cid = identity_h_type0?(dict) and to_unicode != %{}

    decoder = Decoder.build_decoder(to_unicode, encoding, two_byte: cid)
    {metrics, cid_metrics} = load_metrics(cid, doc, dict)

    {:ok, %{dict: dict, decoder: decoder, metrics: metrics, cid_metrics: cid_metrics, cid: cid}}
  end

  def load(_doc, _other), do: :error

  defp load_metrics(true, doc, dict), do: {nil, load_cid_metrics(doc, dict)}
  defp load_metrics(false, doc, dict), do: {to_metrics(Metrics.from_font_dict(doc, dict)), nil}

  defp to_metrics({:ok, %Metrics{} = m}), do: m
  defp to_metrics(_), do: nil

  defp identity_h_type0?(dict), do: dict[:Subtype] == :Type0 and identity_h?(dict[:Encoding])

  defp identity_h?(:"Identity-H"), do: true
  defp identity_h?("Identity-H"), do: true
  defp identity_h?(%PdfEx.COS.Name{value: "Identity-H"}), do: true
  defp identity_h?(_), do: false

  defp load_cid_metrics(doc, dict) do
    with [first | _] <- deref(doc, dict[:DescendantFonts]),
         desc when is_map(desc) <- deref(doc, first),
         {:ok, m} <- CIDMetrics.from_descendant(doc, desc) do
      m
    else
      _ -> nil
    end
  end

  defp deref(doc, %Reference{id: id, gen: gen}) do
    case Resolver.resolve(doc, {id, gen}) do
      {:ok, v} -> v
      _ -> nil
    end
  end

  defp deref(_doc, v), do: v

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
