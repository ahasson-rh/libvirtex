defmodule HypervisorSchedulerModule.Ledger do
  @moduledoc "Crash-safe, serialized local capacity reservations."
  use GenServer

  alias LibvirtexCore.Error

  def start_link(options),
    do: GenServer.start_link(__MODULE__, options, name: Keyword.fetch!(options, :name))

  def hold(server, id, resources, expires_at),
    do: GenServer.call(server, {:hold, id, resources, expires_at})

  def commit(server, id), do: GenServer.call(server, {:commit, id})
  def release(server, id), do: GenServer.call(server, {:release, id})
  def reservations(server), do: GenServer.call(server, :reservations)
  def usage(server), do: GenServer.call(server, :usage)

  @impl true
  def init(options) do
    path = Path.join(Keyword.fetch!(options, :state_dir), "reservations.term")
    File.mkdir_p!(Path.dirname(path))
    {:ok, %{path: path, reservations: load(path)} |> expire()}
  end

  @impl true
  def handle_call({:hold, id, resources, expires_at}, _from, state) do
    state = expire(state)

    case Map.fetch(state.reservations, id) do
      {:ok, reservation} ->
        {:reply, {:ok, reservation}, state}

      :error ->
        reservation = %{id: id, resources: resources, state: :held, expires_at: expires_at}
        state = persist(%{state | reservations: Map.put(state.reservations, id, reservation)})
        {:reply, {:ok, reservation}, state}
    end
  end

  def handle_call({:commit, id}, _from, state), do: transition(state, id, :held, :committed)

  def handle_call({:release, id}, _from, state) do
    {reservation, reservations} = Map.pop(state.reservations, id)

    {:reply,
     if(reservation, do: :ok, else: {:error, Error.new(:not_found, "reservation not found")}),
     persist(%{state | reservations: reservations})}
  end

  def handle_call(:reservations, _from, state) do
    state = expire(state)
    {:reply, state.reservations, state}
  end

  def handle_call(:usage, _from, state) do
    state = expire(state)
    {:reply, sum(state.reservations), state}
  end

  defp transition(state, id, expected, next) do
    case Map.get(state.reservations, id) do
      %{state: ^next} = reservation ->
        {:reply, {:ok, reservation}, state}

      %{state: ^expected} = reservation ->
        next_reservation = %{reservation | state: next}

        state =
          persist(%{state | reservations: Map.put(state.reservations, id, next_reservation)})

        {:reply, {:ok, next_reservation}, state}

      nil ->
        {:reply, {:error, Error.new(:not_found, "reservation not found")}, state}

      _ ->
        {:reply, {:error, Error.new(:conflict, "invalid reservation transition")}, state}
    end
  end

  defp expire(state) do
    now = System.system_time(:millisecond)

    reservations =
      Map.reject(state.reservations, fn {_id, reservation} ->
        reservation.state == :held and reservation.expires_at <= now
      end)

    if reservations == state.reservations,
      do: state,
      else: persist(%{state | reservations: reservations})
  end

  defp sum(reservations) do
    Enum.reduce(reservations, %{ram_bytes: 0, vcpus: 0}, fn {_id, %{resources: resources}}, acc ->
      %{ram_bytes: acc.ram_bytes + resources.ram_bytes, vcpus: acc.vcpus + resources.vcpus}
    end)
  end

  defp load(path) do
    case File.read(path) do
      {:ok, binary} -> :erlang.binary_to_term(binary, [:safe])
      {:error, :enoent} -> %{}
      {:error, reason} -> raise "unable to read reservation ledger: #{inspect(reason)}"
    end
  end

  defp persist(state) do
    temporary = state.path <> ".tmp"
    File.write!(temporary, :erlang.term_to_binary(state.reservations))
    File.rename!(temporary, state.path)
    state
  end
end
