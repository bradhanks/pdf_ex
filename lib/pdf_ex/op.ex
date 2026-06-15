defmodule PdfEx.Op do
  @moduledoc """
  Collaborative edit operations as plain structs, plus a pure dispatcher.

  Each op routes to an existing pure edit function — `apply_op/2` adds no state
  and no new editing semantics. New ops implement `PdfEx.Op.Behaviour` and are
  dispatched dynamically by struct module, so adding one is a new file rather
  than a new clause here. No serialization library: wire encoding is the
  consumer's responsibility.
  """

  alias PdfEx.{Document, Error}

  defmodule MoveGlyph do
    @moduledoc "Reposition the glyph `uid` to absolute text-space `x`/`y`."
    @behaviour PdfEx.Op.Behaviour
    @type t :: %__MODULE__{uid: binary(), x: number(), y: number()}
    defstruct [:uid, :x, :y]

    @impl true
    def apply_to(%__MODULE__{uid: uid, x: x, y: y}, doc),
      do: PdfEx.Convert.apply_visual_mutation(doc, uid, %{x: x, y: y})
  end

  defmodule UpdateText do
    @moduledoc "Replace the text of the run containing glyph `uid`."
    @behaviour PdfEx.Op.Behaviour
    @type t :: %__MODULE__{uid: binary(), text: String.t()}
    defstruct [:uid, :text]

    @impl true
    def apply_to(%__MODULE__{uid: uid, text: text}, doc),
      do: PdfEx.ContentEdit.replace_text(doc, uid, text)
  end

  defmodule DeleteGlyph do
    @moduledoc "Delete the single glyph `uid` from its run."
    @behaviour PdfEx.Op.Behaviour
    @type t :: %__MODULE__{uid: binary()}
    defstruct [:uid]

    @impl true
    def apply_to(%__MODULE__{uid: uid}, doc),
      do: PdfEx.ContentEdit.delete_glyph(doc, uid)
  end

  @type t :: MoveGlyph.t() | UpdateText.t() | DeleteGlyph.t()

  @doc """
  Applies an operation to `doc` by dispatching to the op struct's
  `PdfEx.Op.Behaviour` implementation. Anything that isn't an op struct
  implementing the behaviour returns `{:error, :unknown_op}`.
  """
  @spec apply_op(Document.t(), t() | term()) :: {:ok, Document.t()} | {:error, Error.t()}
  def apply_op(%Document{} = doc, %mod{} = op) do
    if function_exported?(mod, :apply_to, 2),
      do: mod.apply_to(op, doc),
      else: {:error, Error.new(:unknown_op)}
  end

  def apply_op(%Document{}, _op), do: {:error, Error.new(:unknown_op)}
end
