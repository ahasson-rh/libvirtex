defmodule CommandControlModule.Fleet do
  @moduledoc "CCM-owned registration, health, enablement, and drain state for HSMs."
  use GenServer
  alias LibvirtexCore.Error

  def start_link(options),
    do: GenServer.start_link(__MODULE__, options, name: Keyword.get(options, :name, __MODULE__))

  def register(server \\ __MODULE__, report), do: GenServer.call(server, {:register, report})

  def set_state(server \\ __MODULE__, id, state),
    do: GenServer.call(server, {:set_state, id, state})

  def report(server \\ __MODULE__, report), do: GenServer.call(server, {:report, report})
  def get(server \\ __MODULE__, id), do: GenServer.call(server, {:get, id})
  def eligible(server \\ __MODULE__, request), do: GenServer.call(server, {:eligible, request})
  def all(server \\ __MODULE__), do: GenServer.call(server, :all)

  @impl true
  def init(options) do
    inventory =
      Keyword.get(options, :inventory, [])
      |> Map.new(fn host -> {host.hypervisor_key, Map.put_new(host, :state, :disabled)} end)

    {:ok, inventory}
  end

  @impl true
  def handle_call({:register, %{hsm_id: id, node_name: node_name} = report}, _from, state) do
    case state[id] do
      %{node_name: ^node_name} = host ->
        host =
          host
          |> Map.merge(Map.drop(report, [:token]))
          |> Map.put(:state, :enabled)
          |> Map.put(:last_heartbeat_at, DateTime.utc_now())

        {:reply, {:ok, host}, Map.put(state, id, host)}

      _ ->
        {:reply, {:error, Error.new(:authentication, "HSM does not match bootstrap inventory")},
         state}
    end
  end

  def handle_call({:register, _}, _from, state),
    do: {:reply, {:error, Error.new(:validation, "invalid HSM registration")}, state}

  def handle_call({:set_state, id, status}, _from, state)
      when status in [:enabled, :disabled, :draining] do
    case state[id] do
      nil -> {:reply, {:error, Error.new(:validation, "unknown hypervisor")}, state}
      host -> {:reply, :ok, Map.put(state, id, Map.put(host, :state, status))}
    end
  end

  def handle_call({:set_state, _, _}, _from, state),
    do: {:reply, {:error, Error.new(:validation, "invalid fleet state")}, state}

  def handle_call({:report, %{hsm_id: id} = report}, _from, state) do
    case state[id] do
      nil ->
        {:reply, {:error, Error.new(:authentication, "unknown HSM")}, state}

      host ->
        {:reply, :ok,
         Map.put(
           state,
           id,
           host |> Map.merge(report) |> Map.put(:last_heartbeat_at, DateTime.utc_now())
         )}
    end
  end

  def handle_call({:report, _}, _from, state),
    do: {:reply, {:error, Error.new(:validation, "invalid HSM report")}, state}

  def handle_call({:get, id}, _from, state), do: {:reply, Map.fetch(state, id), state}
  def handle_call(:all, _from, state), do: {:reply, Map.values(state), state}

  def handle_call({:eligible, request}, _from, state) do
    labels = Map.get(request, :required_host_labels, %{})
    capabilities = Map.get(request, :required_capabilities, [])

    hosts =
      state
      |> Map.values()
      |> Enum.filter(fn host ->
        host.state == :enabled and Map.take(host.labels || %{}, Map.keys(labels)) == labels and
          Enum.all?(capabilities, &(&1 in (host.capabilities || [])))
      end)

    {:reply, hosts, state}
  end
end
