defmodule CommandControlModule.VMControllerTest do
  use ExUnit.Case, async: false
  import Phoenix.ConnTest
  import Plug.Conn

  alias CommandControlModule.Persistence.{OperatorAudit, VMRequest}

  defmodule MemoryRepo do
    def start_link, do: Agent.start_link(fn -> %{requests: %{}} end, name: __MODULE__)

    def transaction(fun) do
      try do
        {:ok, fun.()}
      catch
        {:rollback, error} -> {:error, error}
      end
    end

    def one(_query), do: nil

    def insert!(changeset) do
      record = Ecto.Changeset.apply_action!(changeset, :insert)

      case record do
        %VMRequest{} ->
          Agent.update(__MODULE__, fn state ->
            put_in(state.requests[record.id], record)
          end)

        %OperatorAudit{} ->
          :ok
      end

      record
    end

    def get(VMRequest, id), do: Agent.get(__MODULE__, &get_in(&1.requests[id]))

    def update!(changeset) do
      record = Ecto.Changeset.apply_action!(changeset, :update)
      Agent.update(__MODULE__, fn state -> put_in(state.requests[record.id], record) end)
      record
    end

    def rollback(error), do: throw({:rollback, error})
  end

  @endpoint CommandControlModule.Endpoint

  setup do
    {:ok, memory_repo} = MemoryRepo.start_link()
    Application.put_env(:command_control_module, :api_repo, MemoryRepo)

    _endpoint =
      case CommandControlModule.Endpoint.start_link() do
        {:ok, pid} -> pid
        {:error, {:already_started, pid}} -> pid
      end

    on_exit(fn ->
      Application.delete_env(:command_control_module, :api_repo)
      if Process.alive?(memory_repo), do: Agent.stop(memory_repo)
    end)

    :ok
  end

  test "creates, reads, and deletes a VM through the JSON API" do
    create =
      build_conn()
      |> put_req_header("content-type", "application/json")
      |> put_req_header("x-libvirtex-actor", "operator-1")
      |> post("/api/v1/vms", %{idempotency_key: "create-1", ram_bytes: 1024, vcpus: 1})

    assert create.status == 201

    %{"id" => id, "desired_state" => "running", "lifecycle_state" => "requested"} =
      Jason.decode!(create.resp_body)

    show = build_conn() |> get("/api/v1/vms/#{id}")
    assert show.status == 200
    assert %{"id" => ^id} = Jason.decode!(show.resp_body)

    delete = build_conn() |> delete("/api/v1/vms/#{id}?idempotency_key=delete-1")
    assert delete.status == 200

    assert %{"desired_state" => "absent", "lifecycle_state" => "deleting"} =
             Jason.decode!(delete.resp_body)
  end

  test "returns API validation and not-found errors as JSON" do
    invalid =
      build_conn()
      |> put_req_header("content-type", "application/json")
      |> post("/api/v1/vms", %{idempotency_key: "bad", ram_bytes: 0, vcpus: 1})

    assert invalid.status == 422
    assert %{"error" => %{"message" => _}} = Jason.decode!(invalid.resp_body)

    missing = build_conn() |> get("/api/v1/vms/missing")
    assert missing.status == 404
    assert %{"error" => %{"message" => "not found"}} = Jason.decode!(missing.resp_body)
  end
end
