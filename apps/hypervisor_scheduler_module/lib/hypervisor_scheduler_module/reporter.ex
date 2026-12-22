defmodule HypervisorSchedulerModule.Reporter do
  use GenServer

  def start_link(options),
    do: GenServer.start_link(__MODULE__, options, name: Keyword.fetch!(options, :name))

  def report(server, event), do: GenServer.cast(server, {:report, event})

  def init(options) do
    state = %{
      sink: Keyword.fetch!(options, :sink),
      snapshot: Keyword.fetch!(options, :snapshot),
      interval: Keyword.get(options, :interval, 30_000)
    }

    Process.send_after(self(), :heartbeat, state.interval)
    {:ok, state}
  end

  def handle_cast({:report, event}, state),
    do:
      (
        state.sink.(event)
        {:noreply, state}
      )

  def handle_info(:heartbeat, state),
    do:
      (
        state.sink.(state.snapshot.())
        Process.send_after(self(), :heartbeat, state.interval)
        {:noreply, state}
      )
end
