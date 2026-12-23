defmodule CommandControlModule.Endpoint do
  @moduledoc "Phoenix endpoint foundation for the Phase 4 control API."
  use Phoenix.Endpoint, otp_app: :command_control_module

  plug(CommandControlModule.Router)
end
