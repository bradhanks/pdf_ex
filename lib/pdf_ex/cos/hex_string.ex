defmodule PdfEx.COS.HexString do
  @moduledoc "A PDF hex string `<...>`; `value` holds the hex digits as text."
  @type t :: %__MODULE__{value: binary()}
  defstruct [:value]
end
