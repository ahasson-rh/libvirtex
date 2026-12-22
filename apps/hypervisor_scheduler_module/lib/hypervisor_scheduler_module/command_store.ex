defmodule HypervisorSchedulerModule.CommandStore do
  @moduledoc "Durable results for idempotent HSM commands."
  use GenServer

  alias LibvirtexCore.Error

  def start_link(options),
    do: GenServer.start_link(__MODULE__, options, name: Keyword.fetch!(options, :name))

  def fetch(server, key, command), do: GenServer.call(server, {:fetch, key, command})
  def put(server, key, command, result), do: GenServer.call(server, {:put, key, command, result})

  @impl true
  def init(options) do
    path = Path.join(Keyword.fetch!(options, :state_dir), "commands.term")
    File.mkdir_p!(Path.dirname(path))
    {:ok, %{path: path, commands: load(path)}}
  end

  @impl true
  def handle_call({:fetch, key, command}, _from, state) do
    reply =
      case Map.get(state.commands, key) do
        nil -> :new
        %{command: ^command, result: result} -> {:ok, result}
        _ -> {:error, Error.new(:conflict, "idempotency key was reused for another command")}
      end

    {:reply, reply, state}
  end

  def handle_call({:put, key, command, result}, _from, state) do
    case Map.get(state.commands, key) do
      nil ->
        commands = Map.put(state.commands, key, %{command: command, result: result})
        {:reply, {:ok, result}, persist(%{state | commands: commands})}

      %{command: ^command, result: saved_result} ->
        {:reply, {:ok, saved_result}, state}

      _ ->
        {:reply, {:error, Error.new(:conflict, "idempotency key was reused for another command")},
         state}
    end
  end

  defp load(path) do
    case File.read(path) do
      {:ok, binary} -> :erlang.binary_to_term(binary, [:safe])
      {:error, :enoent} -> %{}
      {:error, reason} -> raise "unable to read command store: #{inspect(reason)}"
    end
  end

  defp persist(state) do
    temporary = state.path <> ".tmp"
    File.write!(temporary, :erlang.term_to_binary(state.commands))
    File.rename!(temporary, state.path)
    state
  end
end
