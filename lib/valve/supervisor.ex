defmodule Valve.Supervisor do
  @moduledoc """
  Top-level supervisor: a unique `Registry` for key to bucket lookups and a
  `DynamicSupervisor` for the buckets themselves.

  Both children are `:one_for_one`, so a crash in the registry restarts only
  the registry. Buckets are transient children of the dynamic supervisor:
  crashes restart them, TTL expiry and `Valve.stop/1` do not.
  """

  use Supervisor

  def start_link(opts) do
    Supervisor.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_opts) do
    children = [
      {Registry, keys: :unique, name: Valve.Registry},
      {DynamicSupervisor, name: Valve.BucketSupervisor, strategy: :one_for_one}
    ]

    Supervisor.init(children, strategy: :one_for_one)
  end
end
