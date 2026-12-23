defmodule CommandControlModule.WorkflowRecovery do
  @moduledoc "Loads durable incomplete workflow operations when CCM starts."
  use GenServer

  alias CommandControlModule.Persistence.WorkflowStore

  def start_link(options),
    do: GenServer.start_link(__MODULE__, options, name: Keyword.get(options, :name, __MODULE__))

  def pending(server \\ __MODULE__), do: GenServer.call(server, :pending)
  def retry(server \\ __MODULE__), do: GenServer.call(server, :retry)

  @impl true
  def init(options) do
    state = %{
      fetch: Keyword.get(options, :fetch, &WorkflowStore.recoverable_workflows/0),
      resume: Keyword.fetch!(options, :resume),
      pending: []
    }

    {:ok, reload(state)}
  end

  @impl true
  def handle_call(:pending, _from, state), do: {:reply, state.pending, state}
  def handle_call(:retry, _from, state), do: {:reply, :ok, reload(state)}

  defp reload(state) do
    pending = state.fetch.()
    :ok = state.resume.(pending)
    %{state | pending: pending}
  end
end
