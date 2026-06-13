defmodule PdfEx.Session do
  @moduledoc """
  Public facade for collaborative editing sessions.

  `open/1` seeds the snapshot and starts a supervised per-document session.
  Writes (`apply_op/2`) are serialized through the session GenServer; reads
  (`fetch/1`) bypass it entirely and read the `CacheOwner`-held ETS snapshot.
  """

  alias PdfEx.{CacheOwner, Document, DocumentSessionServer, Op}

  @type doc_id :: term()

  @spec open(Document.t(), keyword()) :: {:ok, doc_id()} | {:error, term()}
  def open(%Document{} = doc, opts \\ []) do
    doc_id = Keyword.get_lazy(opts, :id, fn -> System.unique_integer([:positive]) end)
    :ets.insert(CacheOwner.table(), {doc_id, doc})

    case DynamicSupervisor.start_child(
           PdfEx.SessionSupervisor,
           {DocumentSessionServer, document_id: doc_id}
         ) do
      {:ok, _pid} -> {:ok, doc_id}
      {:error, {:already_started, _pid}} -> {:ok, doc_id}
      {:error, reason} -> {:error, reason}
    end
  end

  @spec apply_op(doc_id(), Op.t()) :: {:ok, Op.t()} | {:error, PdfEx.Error.t()}
  def apply_op(doc_id, op), do: DocumentSessionServer.apply_operation(doc_id, op)

  @spec submit_op(doc_id(), PdfEx.OT.Pending.t()) ::
          {:ok, Op.t() | :noop, non_neg_integer()} | {:error, PdfEx.Error.t()}
  def submit_op(doc_id, pending), do: DocumentSessionServer.submit(doc_id, pending)

  @spec version(doc_id()) :: non_neg_integer()
  def version(doc_id), do: DocumentSessionServer.version(doc_id)

  @spec fetch(doc_id()) :: {:ok, Document.t()} | {:error, :no_session}
  def fetch(doc_id) do
    case :ets.lookup(CacheOwner.table(), doc_id) do
      [{^doc_id, doc}] -> {:ok, doc}
      [] -> {:error, :no_session}
    end
  end

  @spec whereis(doc_id()) :: pid() | nil
  def whereis(doc_id) do
    case Registry.lookup(PdfEx.SessionRegistry, doc_id) do
      [{pid, _}] -> pid
      [] -> nil
    end
  end

  @spec close(doc_id()) :: :ok
  def close(doc_id) do
    case whereis(doc_id) do
      pid when is_pid(pid) -> DynamicSupervisor.terminate_child(PdfEx.SessionSupervisor, pid)
      nil -> :ok
    end

    :ets.delete(CacheOwner.table(), doc_id)
    :ok
  end
end
