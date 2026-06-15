defmodule PdfEx.COS.Name do
  @moduledoc "A PDF name object (e.g. `/Type`). `value` is an atom for the engine's known names, otherwise a binary (untrusted names never become atoms)."
  @type t :: %__MODULE__{value: atom() | binary()}
  defstruct [:value]
end
