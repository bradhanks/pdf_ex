defmodule PdfEx.CacheOwner do
  @moduledoc false

  use GenServer

  alias PdfEx.Document

  @table :pdf_ex_document_cache

  def start_link(_opts), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  @doc "Stores (or replaces) the snapshot for `doc_id`."
  @spec put(term(), Document.t()) :: :ok
  def put(doc_id, %Document{} = doc) do
    :ets.insert(@table, {doc_id, doc})
    :ok
  end

  @doc "Fetches the snapshot for `doc_id`."
  @spec fetch(term()) :: {:ok, Document.t()} | :error
  def fetch(doc_id) do
    case :ets.lookup(@table, doc_id) do
      [{^doc_id, doc}] -> {:ok, doc}
      [] -> :error
    end
  end

  @doc "Drops the snapshot for `doc_id`."
  @spec delete(term()) :: :ok
  def delete(doc_id) do
    :ets.delete(@table, doc_id)
    :ok
  end

  @impl true
  def init(:ok) do
    :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
    {:ok, %{}}
  end
end
