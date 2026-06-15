defmodule PdfEx.COS.Stream do
  @moduledoc "A PDF stream object: its dictionary plus the raw (still filter-encoded) `raw_bytes`. Decode with `PdfEx.Filter`."
  @type t :: %__MODULE__{
          dictionary: map(),
          raw_bytes: binary()
        }
  defstruct [:dictionary, :raw_bytes]
end
