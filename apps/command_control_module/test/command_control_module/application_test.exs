defmodule CommandControlModule.ApplicationTest do
  use ExUnit.Case, async: false

  alias CommandControlModule.{Application, Repo}

  test "starts its supervisor without a configured repository child" do
    assert {:error, {:already_started, supervisor}} = Application.start(:normal, [])
    assert Process.alive?(supervisor)
  end

  test "uses the PostgreSQL Ecto adapter" do
    assert Repo.__adapter__() == Ecto.Adapters.Postgres
    assert Repo.config()[:otp_app] == :command_control_module
  end
end
