defmodule PdfEx.Model.Glyph do
  @moduledoc """
  A positioned glyph in the page IDM (fix G).

  `id` is the opaque stable UID ("p_<page_obj_id>_g_<seq>"), assigned by
  `PdfEx.Glyphs.index/1` — `nil` straight out of the interpreter.
  `show_op_index`/`glyph_index` locate the glyph inside its content stream
  (0-based show-operator ordinal, character ordinal within that operator).
  `font_ref` is the page-resource font key as a binary (never an atom —
  untrusted input).
  """

  @type t :: %__MODULE__{
          id: binary() | nil,
          char: String.t(),
          char_code: non_neg_integer(),
          font_ref: binary() | nil,
          font_size: float(),
          x: float(),
          y: float(),
          show_op_index: non_neg_integer(),
          glyph_index: non_neg_integer()
        }

  defstruct [
    :id,
    :char,
    :char_code,
    :font_ref,
    :font_size,
    :x,
    :y,
    :show_op_index,
    :glyph_index
  ]
end
