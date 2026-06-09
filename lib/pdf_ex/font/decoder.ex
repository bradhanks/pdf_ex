defmodule PdfEx.Font.Decoder do
  @moduledoc """
  Decodes raw PDF string bytes into UTF-8 text using font metadata.

  Resolution order:
  1. ToUnicode CMap (explicit mapping)
  2. /Encoding dict (standard or difference encoding)
  3. Identity fallback (treat bytes as Latin-1 / identity)
  """

  # WinAnsiEncoding overrides for bytes 128–159 (CP1252 upper range)
  @win_ansi_overrides %{
    128 => "€",
    130 => "‚",
    131 => "ƒ",
    132 => "„",
    133 => "…",
    134 => "†",
    135 => "‡",
    136 => "ˆ",
    137 => "‰",
    138 => "Š",
    139 => "‹",
    140 => "Œ",
    142 => "Ž",
    145 => "'",
    146 => "'",
    147 => "“",
    148 => "”",
    149 => "•",
    150 => "–",
    151 => "—",
    152 => "˜",
    153 => "™",
    154 => "š",
    155 => "›",
    156 => "œ",
    158 => "ž",
    159 => "Ÿ"
  }

  @type decoder ::
          %{to_unicode: map(), encoding: {:standard, atom()} | {:differences, map()}} | nil

  @spec decode(binary(), decoder()) :: String.t()
  def decode(bytes, nil), do: bytes

  def decode(bytes, %{to_unicode: to_unicode, encoding: encoding}) do
    has_two_byte = to_unicode != %{} and Enum.any?(Map.keys(to_unicode), &(&1 > 255))

    if has_two_byte do
      decode_two_byte(bytes, to_unicode, encoding)
    else
      decode_one_byte(bytes, to_unicode, encoding)
    end
  end

  @spec build_decoder(map() | nil, map() | nil) :: decoder()
  def build_decoder(to_unicode_map, encoding_map) do
    to_unicode = to_unicode_map || %{}
    encoding = parse_encoding(encoding_map)
    %{to_unicode: to_unicode, encoding: encoding}
  end

  @spec parse_differences(list()) :: map()
  def parse_differences(differences) when is_list(differences) do
    {_, result} =
      Enum.reduce(differences, {0, %{}}, fn
        code, {_current, acc} when is_integer(code) ->
          {code, acc}

        name, {current, acc} when is_atom(name) ->
          {current + 1, Map.put(acc, current, Atom.to_string(name))}

        %PdfEx.COS.Name{value: name}, {current, acc} ->
          {current + 1, Map.put(acc, current, name)}

        _, state ->
          state
      end)

    result
  end

  def parse_differences(_), do: %{}

  # ---------------------------------------------------------------------------
  # Private
  # ---------------------------------------------------------------------------

  defp parse_encoding(nil), do: {:standard, :win_ansi}

  defp parse_encoding(%{Differences: diffs}) when is_list(diffs) do
    {:differences, parse_differences(diffs)}
  end

  defp parse_encoding(%{BaseEncoding: base}) do
    {:standard, base}
  end

  defp parse_encoding(_), do: {:standard, :win_ansi}

  defp decode_one_byte(bytes, to_unicode, encoding) do
    bytes
    |> :binary.bin_to_list()
    |> Enum.map_join("", fn code ->
      cond do
        Map.has_key?(to_unicode, code) ->
          to_unicode[code]

        true ->
          apply_encoding(code, encoding)
      end
    end)
  end

  defp decode_two_byte(<<>>, _to_unicode, _encoding), do: ""

  defp decode_two_byte(<<code::integer-size(16), rest::binary>>, to_unicode, encoding) do
    char =
      cond do
        Map.has_key?(to_unicode, code) -> to_unicode[code]
        code < 256 -> apply_encoding(code, encoding)
        code in 0xD800..0xDFFF -> "�"
        true -> <<code::utf8>>
      end

    char <> decode_two_byte(rest, to_unicode, encoding)
  end

  defp decode_two_byte(<<_>>, _to_unicode, _encoding), do: ""

  defp apply_encoding(code, {:differences, diff_map}) do
    case Map.get(diff_map, code) do
      nil -> latin1_to_utf8(code)
      name -> glyph_name_to_char(name)
    end
  end

  defp apply_encoding(code, {:standard, :win_ansi}) do
    Map.get(@win_ansi_overrides, code) || latin1_to_utf8(code)
  end

  defp apply_encoding(code, _), do: latin1_to_utf8(code)

  defp latin1_to_utf8(code) when code < 128, do: <<code>>
  defp latin1_to_utf8(code), do: <<code::utf8>>

  # Very small subset of glyph names — enough for common punctuation
  @glyph_map %{
    "space" => " ",
    "hyphen" => "-",
    "endash" => "–",
    "emdash" => "—",
    "quoteright" => "'",
    "quoteleft" => "'",
    "quotedblright" => "”",
    "quotedblleft" => "“",
    "bullet" => "•",
    "ellipsis" => "…",
    "fi" => "fi",
    "fl" => "fl"
  }

  defp glyph_name_to_char(name) do
    Map.get(@glyph_map, name, "")
  end
end
