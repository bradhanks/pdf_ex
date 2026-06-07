defmodule PdfEx.Binary do
  @moduledoc """
  Helpers for safe binary handling under the BEAM's Refc binary model.

  Sub-binaries extracted from large Refc binaries keep the entire parent binary alive.
  Call `safe_copy/1` before storing any slice in a long-lived struct to break that link.
  """

  @spec safe_copy(binary()) :: binary()
  def safe_copy(bin) when is_binary(bin), do: :binary.copy(bin)
end
