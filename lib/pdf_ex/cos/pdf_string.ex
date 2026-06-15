defmodule PdfEx.COS.PdfString do
  @moduledoc false

  @spec escape(binary()) :: binary()
  def escape(bin) when is_binary(bin) do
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
