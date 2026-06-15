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

  @doc "Resolves a glyph `uid` to its stable `Addr` (immune to the seq-based UID renumbering a text edit causes)."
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

  @doc "Resolves a stable `Addr` back to the current glyph `uid` in `doc`."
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

  @doc "Builds a `Pending` op in stable-address space from `op`, tagged with the `base_version` it was built against."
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

  @doc """
  Transforms `b` to apply after the already-applied concurrent `a` (same base).
  Returns `:noop` when `b`'s intent is subsumed. See the spec's locked matrix.
  """
  # TODO(roadmap): transform_against composes `b` against already-transformed
  # log entries rather than original-base ops — the classic TP1 trap. Pairwise
  # cases hold, but >=3 concurrent same-run edits (e.g. adjacent deletes) are not
  # proven convergent. Add a 3-client adjacent-delete property test and, if it
  # diverges, transform against original-base ops with proper inclusion.
  @spec transform(Pending.t(), Pending.t()) :: {:ok, Pending.t()} | :noop
  def transform(%Pending{} = b, %Pending{} = a) do
    if run_key(a) == run_key(b), do: same_run(b, a), else: {:ok, b}
  end

  @doc "Folds `transform/2` over the `applied` concurrent ops; short-circuits to `:noop` if any transform drops `pending`."
  @spec transform_against(Pending.t(), [Pending.t()]) :: {:ok, Pending.t()} | :noop
  def transform_against(%Pending{} = pending, applied) when is_list(applied) do
    Enum.reduce_while(applied, {:ok, pending}, fn a, {:ok, p} ->
      case transform(p, a) do
        :noop -> {:halt, :noop}
        {:ok, p2} -> {:cont, {:ok, p2}}
      end
    end)
  end

  defp run_key(%Pending{addr: %Addr{contents_ref: c, op_index: o}}), do: {c, o}

  defp same_run(_b, %Pending{kind: :update}), do: :noop

  defp same_run(%Pending{kind: :update} = b, %Pending{kind: :delete}), do: {:ok, b}

  defp same_run(%Pending{kind: kind} = b, %Pending{kind: :delete} = a)
       when kind in [:delete, :move],
       do: shift_after_delete(b, b.addr.glyph_idx, a.addr.glyph_idx)

  defp same_run(b, %Pending{kind: :move}), do: {:ok, b}

  defp shift_after_delete(_b, same, same), do: :noop
  defp shift_after_delete(b, b_idx, a_idx) when b_idx > a_idx, do: {:ok, dec_idx(b)}
  defp shift_after_delete(b, _b_idx, _a_idx), do: {:ok, b}

  defp dec_idx(%Pending{addr: addr} = p),
    do: %{p | addr: %{addr | glyph_idx: addr.glyph_idx - 1}}

  defp decompose(%Op.MoveGlyph{uid: u, x: x, y: y}), do: {u, :move, %{x: x, y: y}}
  defp decompose(%Op.UpdateText{uid: u, text: t}), do: {u, :update, %{text: t}}
  defp decompose(%Op.DeleteGlyph{uid: u}), do: {u, :delete, %{}}

  @doc "Resolves a `Pending` back to a concrete `PdfEx.Op` against the current document."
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
