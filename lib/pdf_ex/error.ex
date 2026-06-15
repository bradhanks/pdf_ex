defmodule PdfEx.Error do
  @moduledoc """
  The single error struct returned across the public API.

  Every malformed-input or edit failure surfaces as
  `{:error, %PdfEx.Error{reason: atom(), message: String.t()}}` — the library
  never raises on bad files. `reason` is a stable atom for matching; `message`
  is human-readable context.
  """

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
