defmodule PdfEx.Binary do
  @moduledoc false

  @spec safe_copy(binary()) :: binary()
  def safe_copy(bin) when is_binary(bin), do: :binary.copy(bin)
end
