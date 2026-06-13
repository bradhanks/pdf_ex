defmodule PdfEx.DocumentSessionServer do
  @moduledoc """
  One write-coordination GenServer per document (via `Registry`, under
  `DynamicSupervisor`, `restart: :transient`). Owns only `op_history` and
  `dirty_set`; the document snapshot lives in the `CacheOwner`-held ETS table,
  so a crash + restart re-reads the surviving snapshot (undo history is lost).

  Writes are serialized `call`s wrapped in a `:telemetry` span. Reads do not go
  through this process (see `PdfEx.Session.fetch/1`).
  """

  use GenServer, restart: :transient

  alias PdfEx.{CacheOwner, Op}

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    id = Keyword.fetch!(opts, :document_id)
    GenServer.start_link(__MODULE__, id, name: via(id))
  end

  @spec apply_operation(term(), Op.t()) :: {:ok, Op.t()} | {:error, PdfEx.Error.t()}
  def apply_operation(doc_id, op), do: GenServer.call(via(doc_id), {:apply, op})

  defp via(id), do: {:via, Registry, {PdfEx.SessionRegistry, id}}

  @impl true
  def init(document_id), do: {:ok, %{document_id: document_id, op_history: [], dirty_set: %{}}}

  @impl true
  def handle_call({:apply, op}, _from, state) do
    :telemetry.span([:pdf_ex, :session, :apply], %{document_id: state.document_id}, fn ->
      result = do_apply(op, state)
      {result, %{}}
    end)
  end

  defp do_apply(op, state) do
    with {:ok, doc} <- fetch_projection(state.document_id),
         {:ok, updated} <- Op.apply_op(doc, op) do
      :ets.insert(CacheOwner.table(), {state.document_id, updated})

      {:reply, {:ok, op},
       %{state | op_history: [op | state.op_history], dirty_set: updated.dirty_objects}}
    else
      {:error, _} = err -> {:reply, err, state}
    end
  end

  defp fetch_projection(doc_id) do
    case :ets.lookup(CacheOwner.table(), doc_id) do
      [{^doc_id, doc}] -> {:ok, doc}
      [] -> {:error, PdfEx.Error.new(:no_session)}
    end
  end
end
