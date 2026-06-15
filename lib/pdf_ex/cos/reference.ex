defmodule PdfEx.COS.Reference do
  @moduledoc "An indirect-object reference (`id gen R`)."
  @type t :: %__MODULE__{id: pos_integer(), gen: non_neg_integer()}
  defstruct [:id, :gen]
end
