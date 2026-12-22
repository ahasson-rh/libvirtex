defmodule LibvirtexCore.Lifecycle do
  @moduledoc "Explicit transitions for durable workflow records."

  alias LibvirtexCore.Error
  alias LibvirtexCore.Domain.{DNSRecord, Operation, PlanAddressReservation, PlanDeployment}

  @operation %{
    pending: [:running, :failed],
    running: [:completed, :failed],
    completed: [],
    failed: [:pending]
  }
  @dns %{
    pending: [:published, :failed],
    published: [:deleting, :failed],
    deleting: [:deleted, :failed],
    deleted: [],
    failed: [:pending]
  }
  @deployment %{
    pending: [:deploying, :failed],
    deploying: [:active, :failed, :rolling_back],
    active: [:rolling_back],
    rolling_back: [:rolled_back, :failed],
    rolled_back: [],
    failed: []
  }
  @reservation %{
    pending: [:reserved, :failed],
    reserved: [:release_pending],
    release_pending: [:released, :failed],
    released: [],
    failed: []
  }

  @spec transition(Operation.t(), atom()) :: {:ok, Operation.t()} | {:error, Error.t()}
  def transition(%Operation{} = record, state), do: transition(record, state, @operation)

  @spec transition(DNSRecord.t(), atom()) :: {:ok, DNSRecord.t()} | {:error, Error.t()}
  def transition(%DNSRecord{} = record, state), do: transition(record, state, @dns)

  @spec transition(PlanDeployment.t(), atom()) :: {:ok, PlanDeployment.t()} | {:error, Error.t()}
  def transition(%PlanDeployment{} = record, state), do: transition(record, state, @deployment)

  @spec transition(PlanAddressReservation.t(), atom()) ::
          {:ok, PlanAddressReservation.t()} | {:error, Error.t()}
  def transition(%PlanAddressReservation{} = record, state),
    do: transition(record, state, @reservation)

  defp transition(%{state: current} = record, state, transitions) do
    if state in Map.fetch!(transitions, current) do
      {:ok, %{record | state: state}}
    else
      {:error,
       Error.new(:conflict, "invalid lifecycle transition", details: %{from: current, to: state})}
    end
  end
end
