defmodule PdfEx.CacheOwner do
  @moduledoc false

  use GenServer

  @table :pdf_ex_document_cache

  @spec table() :: atom()
  def table, do: @table

  def start_link(_opts), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  @impl true
  def init(:ok) do
    :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
    {:ok, %{}}
  end
end
