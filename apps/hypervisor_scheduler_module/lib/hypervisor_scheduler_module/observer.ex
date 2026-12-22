defmodule HypervisorSchedulerModule.Observer do
  @moduledoc "Periodically reconciles libvirt observation with local HSM state."
  use GenServer

  def start_link(options),
    do: GenServer.start_link(__MODULE__, options, name: Keyword.fetch!(options, :name))

  def observe(server), do: GenServer.cast(server, :observe)

  @impl true
  def init(options) do
    state = %{
      adapter: Keyword.fetch!(options, :adapter),
      store: Keyword.fetch!(options, :store),
      scheduler: Keyword.fetch!(options, :scheduler),
      reporter: Keyword.fetch!(options, :reporter),
      interval: Keyword.get(options, :interval, 30_000)
    }

    send(self(), :observe)
    {:ok, state}
  end

  @impl true
  def handle_cast(:observe, state), do: {:noreply, reconcile(state)}

  @impl true
  def handle_info(:observe, state) do
    state = reconcile(state)
    Process.send_after(self(), :observe, state.interval)
    {:noreply, state}
  end

  defp reconcile(state) do
    case state.adapter.observe() do
      {:ok, domains} ->
        records = HypervisorSchedulerModule.VMStore.observe(state.store, domains)
        reconcile_drift(state, records, domains)
        usage = unmanaged_usage(domains)
        HypervisorSchedulerModule.Scheduler.report_observed_usage(state.scheduler, usage)

        HypervisorSchedulerModule.Reporter.report(state.reporter, %{
          type: :observed_domains,
          domains: domains
        })

        state

      {:error, reason} ->
        HypervisorSchedulerModule.Reporter.report(state.reporter, %{
          type: :observation_failed,
          reason: reason
        })

        state
    end
  end

  defp unmanaged_usage(domains) do
    Enum.reduce(domains, %{ram_bytes: 0, vcpus: 0}, fn
      %{managed?: false, resources: resources}, usage ->
        %{ram_bytes: usage.ram_bytes + resources.ram_bytes, vcpus: usage.vcpus + resources.vcpus}

      _, usage ->
        usage
    end)
  end

  defp reconcile_drift(state, records, domains) do
    observed =
      Map.new(domains, fn domain ->
        {{domain[:vm_id], domain[:generation]}, domain}
      end)

    Enum.each(records, fn record ->
      domain = Map.get(observed, {record.vm_id, record.generation})

      if record.desired == :running and (is_nil(domain) or domain.state != "running") do
        key = {:observer_reconcile, record.vm_id, record.generation, domain && domain.state}
        _ = HypervisorSchedulerModule.Scheduler.reconcile_vm(state.scheduler, key, record)
      end
    end)
  end
end
