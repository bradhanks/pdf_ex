defmodule PdfEx.Document do
  @type object_id() :: pos_integer()
  @type generation() :: non_neg_integer()
  @type ref_key() :: {object_id(), generation()}

  @type offset_entry() ::
          {:resolved, non_neg_integer()}
          | {:compressed, object_id(), non_neg_integer()}
          | :free

  @type t :: %__MODULE__{
          source: binary(),
          xref_map: %{ref_key() => offset_entry()},
          trailer: map(),
          object_cache: %{ref_key() => any()}
        }

  defstruct source: <<>>,
            xref_map: %{},
            trailer: %{},
            object_cache: %{}
end
