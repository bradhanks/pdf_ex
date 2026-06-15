defmodule PdfEx.COS.LiteralString do
  @moduledoc "A PDF literal string `(...)`; `value` holds the decoded bytes."
  @type t :: %__MODULE__{value: binary()}
  defstruct [:value]
end
