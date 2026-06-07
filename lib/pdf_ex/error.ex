defmodule PdfEx.Error do
  @type reason ::
          :not_a_pdf
          | :malformed_xref
          | :missing_startxref
          | :malformed_object
          | :unsupported_filter
          | :circular_reference
          | :object_not_found
          | :decompression_failed
          | atom()

  @type t :: %__MODULE__{
          reason: reason(),
          message: String.t()
        }

  defstruct [:reason, :message]

  @spec new(reason(), String.t()) :: t()
  def new(reason, message \\ "") do
    %__MODULE__{reason: reason, message: message}
  end
end
