defmodule PdfEx.Application do
  @moduledoc false
  use Application

  @impl true
  def start(_type, _args) do
    children = [
      PdfEx.CacheOwner,
      {Registry, keys: :unique, name: PdfEx.SessionRegistry},
      {DynamicSupervisor, strategy: :one_for_one, name: PdfEx.SessionSupervisor}
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: PdfEx.Supervisor)
  end
end
