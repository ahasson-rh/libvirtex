defmodule CommandControlModule.HSMClient do
  @moduledoc "Routes CCM workflow commands to configured HSM scheduler processes."

  alias HypervisorSchedulerModule.Scheduler
  alias LibvirtexCore.Error

  def callbacks(schedulers) when is_map(schedulers) do
    %{
      commit: fn hsm_id, key, reservation_id ->
        with_scheduler(schedulers, hsm_id, &Scheduler.commit(&1, key, reservation_id))
      end,
      release: fn hsm_id, key, reservation_id ->
        with_scheduler(schedulers, hsm_id, &Scheduler.release(&1, key, reservation_id))
      end,
      ensure: fn hsm_id, key, command ->
        with_scheduler(schedulers, hsm_id, &Scheduler.ensure_command(&1, key, command))
      end,
      delete: fn hsm_id, key, placement ->
        record = %{
          vm_id: Map.get(placement, :vm_id, Map.get(placement, :vm_request_id)),
          generation: placement.generation,
          desired: :absent,
          domain_spec: Map.get(placement, :domain_spec, %{})
        }

        with_scheduler(schedulers, hsm_id, &Scheduler.delete_vm(&1, key, record))
      end
    }
  end

  defp with_scheduler(schedulers, hsm_id, command) do
    case Map.fetch(schedulers, hsm_id) do
      {:ok, scheduler} -> command.(scheduler)
      :error -> {:error, Error.new(:unavailable, "elected HSM is not connected")}
    end
  end
end
