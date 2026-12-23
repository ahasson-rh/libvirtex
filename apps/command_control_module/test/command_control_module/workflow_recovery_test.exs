defmodule CommandControlModule.WorkflowRecoveryTest do
  use ExUnit.Case, async: true

  alias CommandControlModule.WorkflowRecovery

  test "loads persisted incomplete operations at startup and can retry the scan" do
    name = String.to_atom("workflow_recovery_#{System.unique_integer([:positive])}")
    test_pid = self()
    operation = %{vm_request_id: "vm-1", idempotency_key: "vm-1:ensure", state: "running"}

    start_supervised!(
      {WorkflowRecovery,
       name: name,
       fetch: fn -> [operation] end,
       resume: fn operations ->
         send(test_pid, {:resume, operations})
         :ok
       end}
    )

    assert_receive {:resume, [^operation]}
    assert [^operation] = WorkflowRecovery.pending(name)
    assert :ok = WorkflowRecovery.retry(name)
    assert_receive {:resume, [^operation]}
  end
end
