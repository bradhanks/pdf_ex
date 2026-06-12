defmodule PdfEx.Filter do
  @moduledoc """
  Single entry point for stream filter dispatch.

  Normalizes every legal `/Filter` form — absent, a single name, or an
  array of names (with the `/F` abbreviation), plus the matching
  `/DecodeParms`//`/DP` forms (dict, array of dicts/nulls, absent) — and
  applies the decode chain in order.

  Two variants serve the two caller postures:

    * `decode/1` — strict: unsupported filters and decode failures are
      errors. For structural streams (xref streams, object streams) whose
      bytes are useless undecoded.
    * `decode_lenient/1` — best-effort: any failure returns the raw bytes
      unchanged. For content extraction, where partial output beats none.
  """

  alias PdfEx.COS.Stream
  alias PdfEx.Filter.FlateDecode

  @type error_reason :: atom() | tuple()

  @spec decode(Stream.t()) :: {:ok, binary()} | {:error, error_reason()}
  def decode(%Stream{dictionary: dict, raw_bytes: bytes}) when is_map(dict) do
    filters = normalize_to_list(dict[:Filter] || dict[:F])
    parms = normalize_to_list(dict[:DecodeParms] || dict[:DP])
    decode_chain(filters, bytes, parms)
  end

  @spec decode_lenient(Stream.t()) :: binary()
  def decode_lenient(%Stream{raw_bytes: bytes} = stream) do
    case decode(stream) do
      {:ok, data} -> data
      {:error, _} -> bytes
    end
  end

  defp decode_chain([], bytes, _parms), do: {:ok, bytes}

  defp decode_chain([:FlateDecode | rest], bytes, parms_list) do
    {parms, more} = pop_parms(parms_list)

    case FlateDecode.decode(bytes, normalize_parms(parms)) do
      {:ok, decoded} -> decode_chain(rest, decoded, more)
      {:error, _} = err -> err
    end
  end

  defp decode_chain([other | _rest], _bytes, _parms),
    do: {:error, {:unsupported_filter, other}}

  # /DecodeParms may be shorter than the filter array (or absent entirely);
  # missing entries mean "no parameters" for that stage.
  defp pop_parms([p | rest]), do: {p, rest}
  defp pop_parms([]), do: {nil, []}

  defp normalize_to_list(nil), do: []
  defp normalize_to_list(list) when is_list(list), do: list
  defp normalize_to_list(single), do: [single]

  # Indirect (%Reference{}) DecodeParms are not resolved here — that would
  # require threading the Document through every decode call. They are rare
  # in practice; treat them (and any other non-dict) as "no parameters".
  defp normalize_parms(parms) when is_map(parms) and not is_struct(parms), do: parms
  defp normalize_parms(_), do: nil
end
