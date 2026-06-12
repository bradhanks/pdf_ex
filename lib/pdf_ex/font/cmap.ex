defmodule PdfEx.Font.CMap do
  @moduledoc """
  Parses PDF ToUnicode CMap streams.

  Handles beginbfchar/endbfchar (single mappings) and
  beginbfrange/endbfrange (range mappings) sections.
  Returns a map of char_code (integer) → utf8_string.
  """

  @spec parse(binary()) :: map()
  def parse(bin) when is_binary(bin) do
    Map.merge(parse_bfchars(bin), parse_bfranges(bin))
  end

  def parse(_), do: %{}

  # Extract mappings from beginbfchar...endbfchar sections
  defp parse_bfchars(bin) do
    ~r/beginbfchar\s+(.*?)\s*endbfchar/s
    |> Regex.scan(bin)
    |> Enum.reduce(%{}, fn [_, block], acc ->
      ~r/<([0-9A-Fa-f]+)>\s+<([0-9A-Fa-f]+)>/
      |> Regex.scan(block)
      |> Enum.reduce(acc, fn [_, src_hex, dst_hex], inner ->
        src = String.to_integer(src_hex, 16)
        dst = decode_utf16_hex(dst_hex)
        Map.put(inner, src, dst)
      end)
    end)
  end

  # Extract mappings from beginbfrange...endbfrange sections
  defp parse_bfranges(bin) do
    ~r/beginbfrange\s+(.*?)\s*endbfrange/s
    |> Regex.scan(bin)
    |> Enum.reduce(%{}, fn [_, block], acc ->
      ~r/<([0-9A-Fa-f]+)>\s+<([0-9A-Fa-f]+)>\s+<([0-9A-Fa-f]+)>/
      |> Regex.scan(block)
      |> Enum.reduce(acc, fn [_, lo_hex, hi_hex, start_hex], inner ->
        lo = String.to_integer(lo_hex, 16)
        hi = String.to_integer(hi_hex, 16)
        start_cp = String.to_integer(start_hex, 16)

        # Skip malformed descending ranges (negative offsets) and bound the
        # expansion (a hostile <000000> <FFFFFF> range is an allocation bomb).
        if hi < lo or hi - lo > 0xFFFF do
          inner
        else
          Enum.reduce(lo..hi, inner, fn code, m ->
            Map.put(m, code, encode_codepoint(start_cp + (code - lo)))
          end)
        end
      end)
    end)
  end

  # UTF-16 surrogates (0xD800..0xDFFF) and out-of-range values are not valid
  # Unicode scalar values — emit the replacement character, never crash.
  defp encode_codepoint(cp) when cp in 0..0xD7FF or cp in 0xE000..0x10FFFF, do: <<cp::utf8>>
  defp encode_codepoint(_), do: "�"

  # PDF hex strings may have an odd digit count — the final digit is
  # implicitly padded with 0 (ISO 32000 §7.3.4.3). Hostile CMaps hit this.
  defp decode_utf16_hex(hex) do
    padded = if rem(byte_size(hex), 2) == 1, do: hex <> "0", else: hex

    case Base.decode16(padded, case: :mixed) do
      {:ok, bytes} ->
        case :unicode.characters_to_binary(bytes, {:utf16, :big}, :utf8) do
          utf8 when is_binary(utf8) -> utf8
          _ -> bytes
        end

      :error ->
        ""
    end
  end
end
