# This file is responsible for configuring your umbrella
# and **all applications** and their dependencies with the
# help of the Config module.
#
# Note that all applications in your umbrella share the
# same configuration and dependencies, which is why they
# all use the same configuration file. If you want different
# configurations or dependencies per app, it is best to
# move said applications out of the umbrella.
import Config

config :command_control_module,
  ecto_repos: [CommandControlModule.Repo]

config :command_control_module, CommandControlModule.Endpoint,
  url: [host: "localhost"],
  render_errors: [formats: [json: CommandControlModule.ErrorJSON], layout: false],
  server: false

config :command_control_module, CommandControlModule.Repo,
  url:
    System.get_env(
      "LIBVIRTEX_DATABASE_URL",
      "postgresql://libvirtex:libvirtex_dev_password@127.0.0.1:54329/libvirtex_dev"
    ),
  pool_size: 5

if config_env() == :test do
  config :logger, level: :warning
end

# Sample configuration:
#
#     config :logger, :default_handler,
#       level: :info
#
#     config :logger, :default_formatter,
#       format: "$date $time [$level] $metadata$message\n",
#       metadata: [:user_id]
#
