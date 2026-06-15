defmodule PdfEx.Content.Number do
  @moduledoc false

  @doc """
  Formats a number as a PDF content-stream operand: integers stay integers,
  integral floats collapse (`3.0` -> `"3"`), and fractional floats use
  fixed-point with up to 6 decimals — never scientific notation.
  """
  @spec format(number()) :: String.t()
  def format(n) do
    rounded = Float.round(n / 1.0, 6)

    if rounded == Float.round(rounded),
      do: Integer.to_string(trunc(rounded)),
      else: :erlang.float_to_binary(rounded, [:compact, decimals: 6])
  end
end
