defmodule PdfEx.COS.PdfString do
  @moduledoc "ISO 32000-1 literal-string escaping. Single source of truth (reused by ContentEdit later)."

  @spec escape(binary()) :: binary()
  def escape(bin) when is_binary(bin) do
    # Backslash MUST be escaped first, or it double-escapes the rest.
    # CR must be escaped: a conforming reader folds any unescaped EOL inside
    # a literal string to a single LF (§7.3.4.2), silently corrupting bytes.
    # The remaining shorthands keep output single-line and unambiguous.
    bin
    |> String.replace("\\", "\\\\")
    |> String.replace("(", "\\(")
    |> String.replace(")", "\\)")
    |> String.replace("\r", "\\r")
    |> String.replace("\n", "\\n")
    |> String.replace("\t", "\\t")
    |> String.replace("\b", "\\b")
    |> String.replace("\f", "\\f")
  end
end
