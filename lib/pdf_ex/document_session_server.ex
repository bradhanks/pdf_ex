defmodule PdfEx.DocumentSessionServer do
  @moduledoc false

  use GenServer, restart: :transient

  alias PdfEx.{CacheOwner, Op, Telemetry}

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    id = Keyword.fetch!(opts, :document_id)
    GenServer.start_link(__MODULE__, id, name: via(id))
  end

  @spec apply_operation(term(), Op.t()) :: {:ok, Op.t()} | {:error, PdfEx.Error.t()}
  def apply_operation(doc_id, op), do: GenServer.call(via(doc_id), {:apply, op})

  @spec submit(term(), PdfEx.OT.Pending.t()) ::
          {:ok, Op.t() | :noop, non_neg_integer()} | {:error, PdfEx.Error.t()}
  def submit(doc_id, pending), do: GenServer.call(via(doc_id), {:submit, pending})

  @spec version(term()) :: non_neg_integer()
  def version(doc_id), do: GenServer.call(via(doc_id), :version)

  defp via(id), do: {:via, Registry, {PdfEx.SessionRegistry, id}}

  @impl true
  def init(document_id),
    do: {:ok, %{document_id: document_id, dirty_set: %{}, version: 0, log: []}}

  @impl true
  def handle_call({:apply, op}, _from, state) do
    :telemetry.span(Telemetry.session_apply(), %{document_id: state.document_id}, fn ->
      result = do_apply(op, state)
      {result, %{}}
    end)
  end

  def handle_call(:version, _from, state), do: {:reply, state.version, state}

  def handle_call({:submit, pending}, _from, state) do
    :telemetry.span(Telemetry.session_apply(), %{document_id: state.document_id}, fn ->
      {do_submit(pending, state), %{}}
    end)
  end

  defp do_apply(op, state) do
    with {:ok, doc} <- fetch_projection(state.document_id),
         {:ok, updated} <- Op.apply_op(doc, op) do
      CacheOwner.put(state.document_id, updated)

      {:reply, {:ok, op}, %{state | dirty_set: updated.dirty_objects}}
    else
      {:error, _} = err -> {:reply, err, state}
    end
  end

  defp do_submit(%{base_version: base} = _pending, state) when base > state.version do
    # The client is ahead of the server — e.g. a crash reset version/log to 0
    # while the cache kept the mutated doc (fix J is snapshot-only). Surface the
    # desync instead of transforming against an empty log and mis-applying.
    # TODO(roadmap): rehydrate version+log across restarts so post-crash OT
    # submits transform correctly rather than being rejected.
    {:reply, {:error, PdfEx.Error.new(:version_desync)}, state}
  end

  defp do_submit(pending, state) do
    concurrent = for {v, p} <- state.log, v > pending.base_version, do: p

    case PdfEx.OT.transform_against(pending, concurrent) do
      :noop ->
        {:reply, {:ok, :noop, state.version}, state}

      {:ok, transformed} ->
        with {:ok, doc} <- fetch_projection(state.document_id),
             {:ok, op} <- PdfEx.OT.materialize(doc, transformed),
             {:ok, updated} <- Op.apply_op(doc, op) do
          CacheOwner.put(state.document_id, updated)
          v2 = state.version + 1

          {:reply, {:ok, op, v2},
           %{
             state
             | version: v2,
               # TODO(roadmap): `log` grows unbounded (and O(n) append) — every
               # accepted submit is retained forever. Prune entries older than
               # the oldest live client's base_version once we track connected
               # clients; until then a long-lived session leaks Pending structs.
               log: state.log ++ [{v2, transformed}],
               dirty_set: updated.dirty_objects
           }}
        else
          {:error, _} = err -> {:reply, err, state}
        end
    end
  end

  defp fetch_projection(doc_id) do
    case CacheOwner.fetch(doc_id) do
      {:ok, doc} -> {:ok, doc}
      :error -> {:error, PdfEx.Error.new(:no_session)}
    end
  end
end
