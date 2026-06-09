defmodule PdfEx.COS.PdfString do
  @moduledoc "ISO 32000-1 literal-string escaping. Single source of truth (reused by ContentEdit later)."

  @spec escape(binary()) :: binary()
  def escape(bin) when is_binary(bin) do
    # Backslash MUST be escaped first, or it double-escapes the parens we add.
    bin
    |> String.replace("\\", "\\\\")
    |> String.replace("(", "\\(")
    |> String.replace(")", "\\)")
  end
end
