defmodule CommandControlModule.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children =
      if Application.get_env(:command_control_module, :start_repo, false),
        do: [CommandControlModule.Repo],
        else: []

    children = children ++ workflow_children()

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: CommandControlModule.Supervisor]
    Supervisor.start_link(children, opts)
  end

  defp workflow_children do
    case Application.get_env(:command_control_module, :workflow) do
      nil ->
        []

      options ->
        workflow_options = Keyword.put_new(options, :repo, CommandControlModule.Repo)

        [
          {CommandControlModule.Workflow, workflow_options},
          {CommandControlModule.WorkflowRecovery,
           resume: fn workflows ->
             {:ok, _results} = CommandControlModule.Workflow.recover(workflows)
             :ok
           end}
        ]
    end
  end
end
