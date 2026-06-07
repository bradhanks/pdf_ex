defmodule PdfEx.COS.Stream do
  @type t :: %__MODULE__{
          dictionary: map(),
          raw_bytes: binary()
        }
  defstruct [:dictionary, :raw_bytes]
end
