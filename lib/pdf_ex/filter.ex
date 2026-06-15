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

  Indirect (`%PdfEx.COS.Reference{}`) `/DecodeParms` are treated as "no
  parameters" rather than resolved (rare in practice; resolving would require
  threading the document through every decode call).
  """

  alias PdfEx.COS.{Name, Stream}

  # Built-in codecs. Additional ones are registered without editing this module:
  #   config :pdf_ex, filter_codecs: [MyApp.LZWDecode]
  @builtin_codecs [PdfEx.Filter.FlateDecode]

  @type error_reason :: atom() | tuple()

  @doc "Strictly decodes a stream's filter chain. Unsupported filters or decode failures return `{:error, reason}`."
  @spec decode(Stream.t()) :: {:ok, binary()} | {:error, error_reason()}
  def decode(%Stream{dictionary: dict, raw_bytes: bytes}) when is_map(dict) do
    filters = normalize_to_list(dict[:Filter] || dict[:F])
    parms = normalize_to_list(dict[:DecodeParms] || dict[:DP])
    decode_chain(filters, bytes, parms)
  end

  @doc "Best-effort decode: returns the decoded bytes, or the raw bytes unchanged on any failure."
  @spec decode_lenient(Stream.t()) :: binary()
  def decode_lenient(%Stream{raw_bytes: bytes} = stream) do
    case decode(stream) do
      {:ok, data} -> data
      {:error, _} -> bytes
    end
  end

  defp decode_chain([], bytes, _parms), do: {:ok, bytes}

  defp decode_chain([filter | rest], bytes, parms_list) do
    {parms, more} = pop_parms(parms_list)

    case Map.get(codecs(), filter_key(filter)) do
      nil ->
        {:error, {:unsupported_filter, filter}}

      codec ->
        case codec.decode(bytes, normalize_parms(parms)) do
          {:ok, decoded} -> decode_chain(rest, decoded, more)
          {:error, _} = err -> err
          # A registered codec that breaks the contract must not crash the
          # engine (the no-raise invariant holds even for extension misuse).
          _ -> {:error, {:codec_contract_violation, codec}}
        end
    end
  end

  # name -> codec module. App-env codecs are listed before built-ins so that on
  # a name collision Map.new keeps the LAST — i.e. a built-in (e.g. FlateDecode)
  # can never be silently shadowed by a registration; app codecs only add names.
  defp codecs do
    (Application.get_env(:pdf_ex, :filter_codecs, []) ++ @builtin_codecs)
    |> Enum.flat_map(fn mod -> Enum.map(mod.names(), &{&1, mod}) end)
    |> Map.new()
  end

  defp filter_key(%Name{value: v}), do: v
  defp filter_key(other), do: other

  defp pop_parms([p | rest]), do: {p, rest}
  defp pop_parms([]), do: {nil, []}

  defp normalize_to_list(nil), do: []
  defp normalize_to_list(list) when is_list(list), do: list
  defp normalize_to_list(single), do: [single]

  defp normalize_parms(parms) when is_map(parms) and not is_struct(parms), do: parms
  defp normalize_parms(_), do: nil
end
