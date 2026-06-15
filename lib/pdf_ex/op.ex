defmodule PdfEx.Op do
  @moduledoc """
  Collaborative edit operations as plain structs, plus a pure dispatcher.

  Each op routes to an existing pure edit function — `apply_op/2` adds no state
  and no new editing semantics. No serialization library: wire encoding is the
  consumer's responsibility.
  """

  alias PdfEx.{ContentEdit, Convert, Document, Error}

  defmodule MoveGlyph do
    @moduledoc "Reposition the glyph `uid` to absolute text-space `x`/`y`."
    @type t :: %__MODULE__{uid: binary(), x: number(), y: number()}
    defstruct [:uid, :x, :y]
  end

  defmodule UpdateText do
    @moduledoc "Replace the text of the run containing glyph `uid`."
    @type t :: %__MODULE__{uid: binary(), text: String.t()}
    defstruct [:uid, :text]
  end

  defmodule DeleteGlyph do
    @moduledoc "Delete the single glyph `uid` from its run."
    @type t :: %__MODULE__{uid: binary()}
    defstruct [:uid]
  end

  @type t :: MoveGlyph.t() | UpdateText.t() | DeleteGlyph.t()

  @doc "Applies an operation to `doc`, routing to the matching pure edit function. Unknown ops return `{:error, :unknown_op}`."
  @spec apply_op(Document.t(), t() | term()) :: {:ok, Document.t()} | {:error, Error.t()}
  def apply_op(%Document{} = doc, %MoveGlyph{uid: uid, x: x, y: y}),
    do: Convert.apply_visual_mutation(doc, uid, %{x: x, y: y})

  def apply_op(%Document{} = doc, %UpdateText{uid: uid, text: text}),
    do: ContentEdit.replace_text(doc, uid, text)

  def apply_op(%Document{} = doc, %DeleteGlyph{uid: uid}),
    do: ContentEdit.delete_glyph(doc, uid)

  # TODO(roadmap): replace this closed dispatch with an `Op` behaviour
  # (`@callback apply(t, Document.t()) :: {:ok, Document.t()} | {:error, Error.t()}`)
  # implemented per op-module, so adding a collaborative op (InsertText,
  # SetColor, ...) is a new file rather than an edit to this clause and the three
  # routing targets it hides (Convert/ContentEdit).
  def apply_op(%Document{}, _op), do: {:error, Error.new(:unknown_op)}
end
