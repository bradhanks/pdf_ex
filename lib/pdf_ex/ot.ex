defmodule PdfEx.OT do
  @moduledoc """
  Operational transformation for collaborative editing (Tier 3, T3.1).

  Ops address glyphs by opaque seq-based UID, which a text edit renumbers. OT
  works instead in a **stable address space** `Addr{contents_ref, op_index,
  glyph_idx}`: `op_index` never shifts (edits preserve the show-op count) and
  `glyph_idx` shifts only within a run that lost an earlier glyph. So
  different-run edits commute and the transform only handles same-run cases.
  """

  alias PdfEx.{Document, Error, Glyphs, Op}

  defmodule Addr do
    @moduledoc "Stable glyph address: survives seq-based UID renumbering."
    @type t :: %__MODULE__{
            contents_ref: {pos_integer(), non_neg_integer()},
            op_index: non_neg_integer(),
            glyph_idx: non_neg_integer()
          }
    defstruct [:contents_ref, :op_index, :glyph_idx]
  end

  defmodule Pending do
    @moduledoc "An op in address space, tagged with the base version it was built against."
    @type t :: %__MODULE__{
            kind: :move | :update | :delete,
            addr: Addr.t(),
            base_version: non_neg_integer(),
            x: number() | nil,
            y: number() | nil,
            text: String.t() | nil
          }
    defstruct [:kind, :addr, :base_version, :x, :y, :text]
  end

  @spec address(Document.t(), binary()) :: {:ok, Addr.t()} | {:error, Error.t()}
  def address(%Document{} = doc, uid) do
    with {:ok, indexed} <- Glyphs.index(doc) do
      case indexed.uid_index[uid] do
        {:glyph, cref, op_index, glyph_idx} ->
          {:ok, %Addr{contents_ref: cref, op_index: op_index, glyph_idx: glyph_idx}}

        _ ->
          {:error, Error.new(:unknown_uid)}
      end
    end
  end

  @spec resolve(Document.t(), Addr.t()) :: {:ok, binary()} | {:error, Error.t()}
  def resolve(%Document{} = doc, %Addr{} = addr) do
    with {:ok, indexed} <- Glyphs.index(doc) do
      target = {:glyph, addr.contents_ref, addr.op_index, addr.glyph_idx}

      case Enum.find(indexed.uid_index, fn {_uid, v} -> v == target end) do
        {uid, _v} -> {:ok, uid}
        nil -> {:error, Error.new(:addr_unresolvable)}
      end
    end
  end

  @spec pending(Document.t(), Op.t(), non_neg_integer()) ::
          {:ok, Pending.t()} | {:error, Error.t()}
  def pending(%Document{} = doc, op, base_version) do
    {uid, kind, fields} = decompose(op)

    with {:ok, addr} <- address(doc, uid) do
      addr = if kind == :update, do: %{addr | glyph_idx: 0}, else: addr

      pending =
        struct(Pending, Map.merge(%{kind: kind, addr: addr, base_version: base_version}, fields))

      {:ok, pending}
    end
  end

  defp decompose(%Op.MoveGlyph{uid: u, x: x, y: y}), do: {u, :move, %{x: x, y: y}}
  defp decompose(%Op.UpdateText{uid: u, text: t}), do: {u, :update, %{text: t}}
  defp decompose(%Op.DeleteGlyph{uid: u}), do: {u, :delete, %{}}

  @spec materialize(Document.t(), Pending.t()) :: {:ok, Op.t()} | {:error, Error.t()}
  def materialize(%Document{} = doc, %Pending{} = p) do
    with {:ok, uid} <- resolve(doc, p.addr) do
      op =
        case p.kind do
          :move -> %Op.MoveGlyph{uid: uid, x: p.x, y: p.y}
          :update -> %Op.UpdateText{uid: uid, text: p.text}
          :delete -> %Op.DeleteGlyph{uid: uid}
        end

      {:ok, op}
    end
  end
end
