defmodule CommandControlModule.Router do
  @moduledoc "Minimal, versioned JSON control-plane routing surface."
  use Phoenix.Router

  pipeline :api do
    plug(:accepts, ["json"])
  end

  scope "/api/v1", CommandControlModule do
    pipe_through(:api)
    get("/health", HealthController, :show)
    get("/hypervisors", FleetController, :index)
    patch("/hypervisors/:id", FleetController, :update)
    post("/vms", VMController, :create)
    get("/vms/:id", VMController, :show)
    delete("/vms/:id", VMController, :delete)
  end
end
