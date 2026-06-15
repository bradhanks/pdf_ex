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

  # Cap on retained OT log entries. Submits whose base_version predates the
  # retained window are rejected (we no longer hold the concurrent ops needed to
  # transform them). Overridable via app env for testing.
  @default_max_log 256

  @impl true
  def init(document_id) do
    {:ok,
     %{
       document_id: document_id,
       dirty_set: %{},
       version: 0,
       log: [],
       log_floor: 0,
       max_log: Application.get_env(:pdf_ex, :max_ot_log, @default_max_log)
     }}
  end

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

  defp do_submit(%{base_version: base} = _pending, state)
       when base > state.version or base < state.log_floor do
    # Rejected when the client is ahead of the server (e.g. a crash reset
    # version/log to 0 while the cache kept the mutated doc — fix J is
    # snapshot-only), OR when base_version predates the retained log window so
    # the concurrent ops needed to transform it have been pruned. Either way,
    # surface the desync instead of transforming against an incomplete log.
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
          {log, floor} = append_log(state.log, state.log_floor, {v2, transformed}, state.max_log)

          {:reply, {:ok, op, v2},
           %{state | version: v2, log: log, log_floor: floor, dirty_set: updated.dirty_objects}}
        else
          {:error, _} = err -> {:reply, err, state}
        end
    end
  end

  # Bound the log to the most recent max_log entries. When an entry is dropped,
  # advance the floor to its version so a later submit based on (or before) it
  # is rejected rather than transformed against a now-incomplete log.
  defp append_log(log, floor, entry, max_log) do
    appended = log ++ [entry]

    if length(appended) > max_log do
      [{dropped_version, _} | rest] = appended
      {rest, dropped_version}
    else
      {appended, floor}
    end
  end

  defp fetch_projection(doc_id) do
    case CacheOwner.fetch(doc_id) do
      {:ok, doc} -> {:ok, doc}
      :error -> {:error, PdfEx.Error.new(:no_session)}
    end
  end
end
