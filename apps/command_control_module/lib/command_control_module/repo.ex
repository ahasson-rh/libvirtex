defmodule CommandControlModule.Repo do
  use Ecto.Repo,
    otp_app: :command_control_module,
    adapter: Ecto.Adapters.Postgres
end
