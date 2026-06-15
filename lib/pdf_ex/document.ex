defmodule PdfEx.Document do
  @moduledoc """
  The immutable in-memory representation of an opened PDF.

  Holds the original `source` bytes, the parsed `xref_map` and `trailer`, the
  pending `dirty_objects` overlay (edits, applied at serialize time), and the
  captured revision/xref style needed for byte-exact incremental updates. Lazy
  projections (`glyphs`, `uid_index`) are derived on demand and reset whenever
  the dirty overlay changes (see `commit_dirty/2`). Treated as opaque by
  callers — construct it via `PdfEx.open/1`, never by hand.
  """

  @type object_id() :: pos_integer()
  @type generation() :: non_neg_integer()
  @type ref_key() :: {object_id(), generation()}

  @type offset_entry() ::
          {:resolved, non_neg_integer()}
          | {:compressed, object_id(), non_neg_integer()}
          | :free

  @type dirty_entry() :: {:update, any()} | :free

  @type t :: %__MODULE__{
          source: binary(),
          revision_xref_offset: non_neg_integer() | nil,
          xref_style: :classic | :stream | nil,
          xref_map: %{ref_key() => offset_entry()},
          trailer: map(),
          object_cache: %{ref_key() => any()},
          dirty_objects: %{ref_key() => dirty_entry()},
          glyphs: %{ref_key() => [PdfEx.Model.Glyph.t()]} | nil,
          uid_index:
            %{binary() => {:glyph, ref_key(), non_neg_integer(), non_neg_integer()}} | nil
        }

  defstruct source: <<>>,
            revision_xref_offset: nil,
            xref_style: nil,
            xref_map: %{},
            trailer: %{},
            object_cache: %{},
            dirty_objects: %{},
            glyphs: nil,
            uid_index: nil

  @doc """
  Installs a new dirty overlay and drops the derived projections
  (`glyphs`, `uid_index`) — any object change can invalidate them.

  Every dirty-object write must go through here; updating `dirty_objects`
  with plain struct-update syntax leaves stale projections behind.
  """
  @spec commit_dirty(t(), %{ref_key() => dirty_entry()}) :: t()
  def commit_dirty(%__MODULE__{} = doc, dirty) when is_map(dirty) do
    %{doc | dirty_objects: dirty, glyphs: nil, uid_index: nil}
  end
end
