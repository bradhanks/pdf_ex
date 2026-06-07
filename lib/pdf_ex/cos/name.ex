defmodule PdfEx.COS.Name do
  @type t :: %__MODULE__{value: atom() | binary()}
  defstruct [:value]
end
