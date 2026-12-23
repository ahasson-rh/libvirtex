defmodule CommandControlModule.HTTPBoundaryTest do
  use ExUnit.Case, async: false
  import Phoenix.ConnTest
  import Plug.Conn

  @endpoint CommandControlModule.Endpoint

  setup_all do
    {:ok, _endpoint} = CommandControlModule.Endpoint.start_link()
    :ok
  end

  test "serves the versioned health endpoint as JSON" do
    response = build_conn() |> get("/api/v1/health")

    assert response.status == 200
    assert response.resp_body == ~s({"status":"ok"})
    assert get_resp_header(response, "content-type") == ["application/json; charset=utf-8"]
  end

  test "declares the expected VM routes" do
    assert %{plug: CommandControlModule.VMController, plug_opts: :create} =
             Phoenix.Router.route_info(CommandControlModule.Router, "POST", "/api/v1/vms", "")

    assert %{plug: CommandControlModule.VMController, plug_opts: :delete} =
             Phoenix.Router.route_info(
               CommandControlModule.Router,
               "DELETE",
               "/api/v1/vms/vm-1",
               ""
             )
  end

  test "renders the configured internal-error JSON shape" do
    assert %{error: %{message: "internal server error"}} =
             CommandControlModule.ErrorJSON.render("500.json", %{})
  end
end
