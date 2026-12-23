defmodule CommandControlModule.Scheduling do
  @moduledoc "The CCM-only offer collection and deterministic election policy."
  alias LibvirtexCore.Error
  alias LibvirtexCluster.Registry

  @spec collect(module() | pid(), term(), DateTime.t()) :: {:ok, [map()]} | {:error, Error.t()}
  def collect(registry, request_key, deadline) do
    case Registry.offers(registry, request_key) do
      {:ok, offers} -> {:ok, Enum.filter(offers, &eligible_offer?(&1, deadline))}
      other -> other
    end
  end

  @spec elect(module() | pid(), term(), [map()]) :: {:ok, map()} | {:error, Error.t()}
  def elect(registry, request_key, offers) do
    with {:ok, offer} <- select_offer(offers),
         {:ok, elected} <- Registry.elect(registry, request_key, Map.fetch!(offer, :hsm_id)) do
      {:ok, elected}
    end
  end

  @doc "Lowest projected utilization wins; HSM ID is the stable final tie-breaker."
  @spec select_offer([map()]) :: {:ok, map()} | {:error, Error.t()}
  def select_offer([]), do: {:error, Error.new(:unavailable, "no eligible HSM offers")}

  def select_offer(offers) do
    {:ok,
     Enum.min_by(offers, fn offer ->
       resources = Map.get(offer, :resources, %{})

       {Map.get(resources, :projected_utilization, Map.get(resources, :utilization, 1.0)),
        Map.fetch!(offer, :hsm_id)}
     end)}
  end

  defp eligible_offer?(offer, deadline) do
    case Map.get(offer, :expires_at) do
      %DateTime{} = expires_at ->
        DateTime.compare(expires_at, DateTime.utc_now()) == :gt and
          DateTime.compare(expires_at, deadline) != :lt

      _ ->
        false
    end
  end
end
