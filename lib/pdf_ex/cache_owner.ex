defmodule PdfEx.CacheOwner do
  @moduledoc """
  Owns the public snapshot ETS table (binding constraint J): the table is
  created and held by this `:permanent` process, never by a session, so a
  session crash never destroys the snapshot the restarted session recovers
  from. Sessions read/write the table directly (it is `:public`).
  """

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
