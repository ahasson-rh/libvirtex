defmodule CommandControlModule.FakeIPAM do
  @moduledoc "An in-memory, subnet-aware IPAM adapter for the Phase 4 control-plane slice."
  use GenServer

  alias LibvirtexCore.{Error, Domain.IPLease}

  @behaviour LibvirtexCore.Behaviours.IPAM

  def start_link(options),
    do: GenServer.start_link(__MODULE__, options, name: Keyword.get(options, :name, __MODULE__))

  @impl true
  def reserve(request), do: reserve(__MODULE__, request)
  def reserve(server, request), do: GenServer.call(server, {:reserve, request})
  @impl true
  def confirm(ref), do: confirm(__MODULE__, ref)
  def confirm(server, ref), do: GenServer.call(server, {:confirm, ref})
  @impl true
  def release(ref), do: release(__MODULE__, ref)
  def release(server, ref), do: GenServer.call(server, {:release, ref})
  @impl true
  def lookup(ref), do: lookup(__MODULE__, ref)
  def lookup(server, ref), do: GenServer.call(server, {:lookup, ref})

  @doc "Returns all leases, including released leases, for integration assertions."
  @spec leases(GenServer.server()) :: [IPLease.t()]
  def leases(server \\ __MODULE__), do: GenServer.call(server, :leases)

  @impl true
  def init(options) do
    subnets = Keyword.get(options, :subnets, %{})
    {:ok, %{subnets: normalize_subnets(subnets), keys: %{}, leases: %{}}}
  end

  @impl true
  def handle_call({:reserve, request}, _from, state) do
    with :ok <- validate_request(request) do
      case state.keys[request.idempotency_key] do
        nil -> allocate(request, state)
        ref -> {:reply, {:ok, state.leases[ref]}, state}
      end
    else
      {:error, error} -> {:reply, {:error, error}, state}
    end
  end

  def handle_call({:confirm, ref}, _from, state) do
    case state.leases[ref] do
      nil ->
        {:reply, {:error, Error.new(:validation, "unknown IPAM lease")}, state}

      lease ->
        lease = %{lease | state: :confirmed}
        {:reply, {:ok, lease}, put_in(state.leases[ref], lease)}
    end
  end

  def handle_call({:release, ref}, _from, state) do
    case state.leases[ref] do
      nil ->
        {:reply, :ok, state}

      lease ->
        lease = %{lease | state: :released}
        {:reply, :ok, put_in(state.leases[ref], lease)}
    end
  end

  def handle_call({:lookup, ref}, _from, state), do: {:reply, {:ok, state.leases[ref]}, state}

  def handle_call(:leases, _from, state),
    do: {:reply, state.leases |> Map.values() |> Enum.sort_by(& &1.provider_ref), state}

  defp allocate(request, state) do
    available = Map.get(state.subnets, request.subnet_id, [])

    used =
      for {_ref, lease} <- state.leases,
          lease.subnet_id == request.subnet_id and lease.state != :released,
          do: lease.address

    address = request.requested_address || Enum.find(available, &(&1 not in used))

    if address && address in available && address not in used do
      ref = "fake-" <> request.idempotency_key

      lease = %IPLease{
        provider_ref: ref,
        address: address,
        prefix: 24,
        vm_request_id: request.vm_request_id,
        hypervisor_id: request.hypervisor_id,
        subnet_id: request.subnet_id
      }

      state = %{
        state
        | keys: Map.put(state.keys, request.idempotency_key, ref),
          leases: Map.put(state.leases, ref, lease)
      }

      {:reply, {:ok, lease}, state}
    else
      {:reply,
       {:error, Error.new(:subnet_exhausted, "no addresses available in configured subnet")},
       state}
    end
  end

  defp normalize_subnets(subnets),
    do: Map.new(subnets, fn {id, addresses} -> {id, Enum.map(addresses, &to_string/1)} end)

  defp validate_request(%{
         vm_request_id: id,
         hypervisor_id: host,
         subnet_id: subnet,
         idempotency_key: key
       })
       when is_binary(id) and is_binary(host) and is_binary(subnet) and is_binary(key), do: :ok

  defp validate_request(_),
    do: {:error, Error.new(:validation, "invalid IPAM reservation request")}
end
