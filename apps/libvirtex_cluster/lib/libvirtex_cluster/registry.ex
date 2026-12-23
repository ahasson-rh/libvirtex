defmodule LibvirtexCluster.Registry do
  @moduledoc "The only Mnesia boundary exposed to scheduling applications."
  use GenServer
  alias LibvirtexCore.Error
  @compile {:no_warn_undefined, :mnesia}

  @tables [
    :scheduling_requests,
    :offers,
    :placements,
    :vm_records,
    :topology_claims,
    :hypervisor_reports
  ]

  def start_link(options),
    do: GenServer.start_link(__MODULE__, options, name: Keyword.fetch!(options, :name))

  def publish(server \\ __MODULE__, request), do: call(server, {:publish, request})

  def offer(server \\ __MODULE__, request_key, offer),
    do: call(server, {:offer, request_key, offer})

  @doc "Returns every offer recorded for a request generation through the registry boundary."
  def offers(server \\ __MODULE__, request_key), do: call(server, {:offers, request_key})

  def elect(server \\ __MODULE__, request_key, hsm_id),
    do: call(server, {:elect, request_key, hsm_id})

  def place(server \\ __MODULE__, placement), do: call(server, {:place, placement})
  def report(server \\ __MODULE__, report), do: call(server, {:report, report})
  def record_vm(server \\ __MODULE__, record), do: call(server, {:vm, record})
  def claim_topology(server \\ __MODULE__, claim), do: call(server, {:claim, claim})
  def register(server \\ __MODULE__, registration), do: call(server, {:register, registration})
  def watch(server \\ __MODULE__, pid \\ self()), do: call(server, {:watch, pid})
  def get(server \\ __MODULE__, table, key), do: call(server, {:get, table, key})
  def offers_permitted?(server \\ __MODULE__), do: call(server, :offers_permitted?)
  def tables, do: @tables

  @impl true
  def init(options) do
    config = Keyword.fetch!(options, :config)

    case LibvirtexCluster.MnesiaStore.start(config, @tables) do
      :ok -> {:ok, %{config: config, watchers: %{}}}
      {:error, error} -> {:stop, error}
    end
  end

  @impl true
  def handle_call({:watch, pid}, _from, state) when is_pid(pid) do
    ref = Process.monitor(pid)
    {:reply, :ok, %{state | watchers: Map.put(state.watchers, ref, pid)}}
  end

  def handle_call(:offers_permitted?, _from, state),
    do: {:reply, authority_available?(state.config), state}

  def handle_call({:get, table, key}, _from, state) when table in @tables,
    do: {:reply, read(table, key), state}

  def handle_call({:get, _table, _key}, _from, state),
    do: {:reply, {:error, Error.new(:validation, "unknown registry table")}, state}

  def handle_call({:publish, request}, _from, state),
    do:
      immutable_transaction(
        state,
        :scheduling_requests,
        request_key(request),
        request,
        :published
      )

  def handle_call({:offer, request_key, offer}, _from, state),
    do:
      immutable_transaction(
        state,
        :offers,
        {request_key, field(offer, :hsm_id)},
        offer,
        :offered
      )

  def handle_call({:offers, request_key}, _from, state) do
    result =
      :mnesia.transaction(fn ->
        :mnesia.foldl(
          fn
            {:offers, {^request_key, _hsm_id}, offer}, offers -> [offer | offers]
            _, offers -> offers
          end,
          [],
          :offers
        )
      end)

    case result do
      {:atomic, offers} -> {:reply, {:ok, offers}, state}
      {:aborted, reason} -> {:reply, {:error, unavailable(reason)}, state}
    end
  end

  def handle_call({:place, placement}, _from, state),
    do: transaction(state, :placements, field(placement, :vm_request_id), placement, :placed)

  def handle_call({:report, report}, _from, state),
    do: report_transaction(state, report)

  def handle_call({:vm, record}, _from, state),
    do: transaction(state, :vm_records, field(record, :vm_request_id), record, :vm_recorded)

  def handle_call({:claim, claim}, _from, state),
    do: transaction(state, :topology_claims, field(claim, :id), claim, :claimed)

  def handle_call({:elect, request_key, hsm_id}, _from, %{config: %{role: :ccm}} = state) do
    case :mnesia.transaction(fn -> elect_request(request_key, hsm_id) end) do
      {:atomic, {:ok, request}} ->
        notify(state.watchers, {:elected, request})
        {:reply, {:ok, request}, state}

      {:atomic, {:error, error}} ->
        {:reply, {:error, error}, state}

      {:aborted, reason} ->
        {:reply, {:error, unavailable(reason)}, state}
    end
  end

  def handle_call({:elect, _, _}, _from, state),
    do: {:reply, {:error, Error.new(:authentication, "only CCM may elect placements")}, state}

  def handle_call({:register, registration}, _from, state), do: register_hsm(registration, state)

  @impl true
  def handle_info({:DOWN, ref, :process, _, _}, state),
    do: {:noreply, %{state | watchers: Map.delete(state.watchers, ref)}}

  defp call(server, message), do: GenServer.call(server, message)

  defp transaction(state, table, key, value, event) do
    case :mnesia.transaction(fn -> :mnesia.write({table, key, value}) end) do
      {:atomic, :ok} ->
        notify(state.watchers, {event, value})
        {:reply, :ok, state}

      {:aborted, reason} ->
        {:reply, {:error, unavailable(reason)}, state}
    end
  end

  defp immutable_transaction(state, table, key, value, event) do
    result =
      :mnesia.transaction(fn ->
        case :mnesia.read(table, key) do
          [] ->
            :mnesia.write({table, key, value})
            :ok

          [{^table, ^key, ^value}] ->
            :ok

          _ ->
            {:error, Error.new(:conflict, "conflicting duplicate registry message")}
        end
      end)

    case result do
      {:atomic, :ok} ->
        notify(state.watchers, {event, value})
        {:reply, :ok, state}

      {:atomic, {:error, error}} ->
        {:reply, {:error, error}, state}

      {:aborted, reason} ->
        {:reply, {:error, unavailable(reason)}, state}
    end
  end

  defp report_transaction(state, report) do
    key = field(report, :hsm_id)

    case :mnesia.transaction(fn -> write_fresh_report(key, report) end) do
      {:atomic, :ok} ->
        notify(state.watchers, {:reported, report})
        {:reply, :ok, state}

      {:atomic, {:error, error}} ->
        {:reply, {:error, error}, state}

      {:aborted, reason} ->
        {:reply, {:error, unavailable(reason)}, state}
    end
  end

  defp write_fresh_report(key, report) do
    case :mnesia.read(:hypervisor_reports, key) do
      [{:hypervisor_reports, ^key, current}] ->
        if stale_report?(current, report) do
          {:error, Error.new(:conflict, "stale hypervisor report")}
        else
          :mnesia.write({:hypervisor_reports, key, report})
          :ok
        end

      _ ->
        :mnesia.write({:hypervisor_reports, key, report})
        :ok
    end
  end

  defp read(table, key) do
    case :mnesia.transaction(fn -> :mnesia.read(table, key) end) do
      {:atomic, [{^table, ^key, value}]} -> {:ok, value}
      {:atomic, []} -> :not_found
      {:aborted, reason} -> {:error, unavailable(reason)}
    end
  end

  defp elect_request(key, hsm_id) do
    with [{:scheduling_requests, ^key, request}] <- :mnesia.read(:scheduling_requests, key),
         :open <- field(request, :state, :open),
         [{:offers, {^key, ^hsm_id}, offer}] <- :mnesia.read(:offers, {key, hsm_id}) do
      elected =
        put_field(request, :state, :elected)
        |> put_field(:elected_hsm_id, hsm_id)
        |> put_field(:elected_offer, offer)

      :mnesia.write({:scheduling_requests, key, elected})
      {:ok, elected}
    else
      _ -> {:error, Error.new(:conflict, "request is not open or offer is absent")}
    end
  end

  defp register_hsm(registration, state) do
    hsm_id = field(registration, :hsm_id)
    token = field(registration, :token)
    expected = Map.get(state.config.registration_tokens, hsm_id)
    inventory = Map.get(state.config.inventory, hsm_id)

    ready? =
      field(registration, :reconciled, false) and is_map(field(registration, :full_state, %{}))

    if inventory && secure_equal?(expected, token) && ready? do
      report = registration |> Map.new() |> Map.put(:schedulable, true) |> Map.delete(:token)
      transaction(state, :hypervisor_reports, hsm_id, report, :registered)
    else
      {:reply, {:error, Error.new(:authentication, "unrecognized or unreconciled HSM")}, state}
    end
  end

  defp authority_available?(%{role: :ccm}), do: :mnesia.system_info(:is_running) == :yes
  defp authority_available?(%{seed_nodes: []}), do: false

  defp authority_available?(%{seed_nodes: seeds}),
    do:
      Enum.any?(seeds, &Node.connect(String.to_atom(&1))) and
        :mnesia.system_info(:is_running) == :yes

  defp request_key(request), do: {field(request, :vm_request_id), field(request, :generation)}
  defp field(value, key, default \\ nil) when is_map(value), do: Map.get(value, key, default)
  defp put_field(value, key, field_value), do: Map.put(value, key, field_value)

  defp stale_report?(current, incoming) do
    case {field(current, :sequence), field(incoming, :sequence)} do
      {current_sequence, incoming_sequence}
      when is_integer(current_sequence) and is_integer(incoming_sequence) ->
        incoming_sequence <= current_sequence

      _ ->
        false
    end
  end

  defp notify(watchers, event),
    do: Enum.each(watchers, fn {_, pid} -> send(pid, {:libvirtex_cluster, event}) end)

  defp secure_equal?(left, right) when is_binary(left) and is_binary(right) do
    byte_size(left) == byte_size(right) and :crypto.hash_equals(left, right)
  end

  defp secure_equal?(_, _), do: false

  defp unavailable(reason),
    do:
      Error.new(:unavailable, "shared registry unavailable", details: %{reason: inspect(reason)})
end
