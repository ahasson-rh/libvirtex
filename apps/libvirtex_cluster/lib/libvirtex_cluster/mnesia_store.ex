defmodule LibvirtexCluster.MnesiaStore do
  @moduledoc false

  alias LibvirtexCore.Error

  @compile {:no_warn_undefined, :mnesia}

  @spec start(LibvirtexCluster.Config.t(), [atom()]) :: :ok | {:error, Error.t()}
  def start(config, tables) do
    :ok = load_mnesia()
    File.mkdir_p!(config.mnesia_dir)
    configure_directory(config.mnesia_dir)

    case recovery_mode(config) do
      :bootstrap -> bootstrap(config, tables)
      :recover_local -> recover_local(config, tables)
      :join -> join(config, tables)
    end
  end

  @doc false
  @spec recovery_mode(LibvirtexCluster.Config.t(), keyword()) ::
          :bootstrap | :recover_local | :join
  def recovery_mode(config, options \\ []) do
    running? = Keyword.get(options, :mnesia_running?, mnesia_running?())
    schema? = Keyword.get(options, :schema_present?, schema_present?(config.mnesia_dir))

    cond do
      running? or schema? -> :recover_local
      config.role == :ccm and config.bootstrap? -> :bootstrap
      true -> :join
    end
  end

  defp bootstrap(_config, tables) do
    with :ok <- create_schema(),
         :ok <- start_mnesia(),
         :ok <- create_tables(tables),
         :ok <- wait_for_tables(tables) do
      :ok
    else
      {:error, _} = error -> error
      other -> unavailable(other)
    end
  end

  defp recover_local(config, tables) do
    with :ok <- start_mnesia(),
         :ok <- connect_peers(config.seed_nodes, optional?: true),
         :ok <- ensure_local_copies(tables),
         :ok <- wait_for_tables(tables) do
      :ok
    else
      {:error, _} = error -> error
      other -> unavailable(other)
    end
  end

  # A node with no local Mnesia schema must obtain it from a configured peer;
  # it never creates an isolated replacement cluster.
  defp join(config, tables) do
    with :ok <- start_mnesia(),
         {:ok, peers} <- connect_peers(config.seed_nodes, optional?: false),
         :ok <- add_extra_db_nodes(peers),
         :ok <- wait_for_tables([:schema]),
         :ok <- ensure_schema_copy(),
         :ok <- wait_for_tables(tables),
         :ok <- ensure_local_copies(tables) do
      :ok
    else
      {:error, _} = error -> error
      other -> unavailable(other)
    end
  end

  defp configure_directory(directory) do
    if mnesia_running?() and mnesia_directory() != directory do
      :stopped = :mnesia.stop()
    end

    Application.put_env(:mnesia, :dir, String.to_charlist(directory))
  end

  defp create_schema do
    case :mnesia.create_schema([node()]) do
      :ok -> :ok
      {:error, {_, {:already_exists, _}}} -> :ok
      {:error, {:already_exists, _}} -> :ok
      error -> unavailable(error)
    end
  end

  defp start_mnesia do
    case :mnesia.start() do
      :ok -> :ok
      {:error, {:already_started, :mnesia}} -> :ok
      error -> unavailable(error)
    end
  end

  defp create_tables(tables) do
    Enum.reduce_while(tables, :ok, fn table, :ok ->
      options = [attributes: [:key, :value], type: :set] ++ storage_option()

      case :mnesia.create_table(table, options) do
        {:atomic, :ok} -> {:cont, :ok}
        {:aborted, {:already_exists, _}} -> {:cont, :ok}
        error -> {:halt, unavailable(error)}
      end
    end)
  end

  defp ensure_schema_copy do
    case :mnesia.add_table_copy(:schema, node(), copy_type()) do
      {:atomic, :ok} -> :ok
      {:aborted, {:already_exists, :schema, _}} -> :ok
      error -> unavailable(error)
    end
  end

  defp ensure_local_copies(tables) do
    Enum.reduce_while(tables, :ok, fn table, :ok ->
      case :mnesia.add_table_copy(table, node(), copy_type()) do
        {:atomic, :ok} -> {:cont, :ok}
        {:aborted, {:already_exists, ^table, _}} -> {:cont, :ok}
        error -> {:halt, unavailable(error)}
      end
    end)
  end

  defp connect_peers(seed_nodes, options) do
    peers = seed_nodes |> Enum.map(&String.to_atom/1) |> Enum.filter(&Node.connect/1)

    if peers == [] and not options[:optional?],
      do: {:error, Error.new(:unavailable, "no Mnesia recovery peer is reachable")},
      else: if(options[:optional?], do: :ok, else: {:ok, peers})
  end

  defp add_extra_db_nodes(peers) do
    case :mnesia.change_config(:extra_db_nodes, peers) do
      {:ok, _} -> :ok
      {_, _} = error -> unavailable(error)
    end
  end

  defp wait_for_tables(tables) do
    case :mnesia.wait_for_tables(tables, 5_000) do
      :ok -> :ok
      error -> unavailable(error)
    end
  end

  defp schema_present?(directory) do
    case File.ls(directory) do
      {:ok, files} -> Enum.any?(files, &String.starts_with?(&1, "schema."))
      _ -> false
    end
  end

  defp mnesia_running? do
    :ok = load_mnesia()
    :mnesia.system_info(:is_running) == :yes
  end

  defp mnesia_directory do
    :mnesia.system_info(:directory) |> List.to_string()
  end

  defp load_mnesia do
    case :application.load(:mnesia) do
      :ok -> :ok
      {:error, {:already_loaded, :mnesia}} -> :ok
    end
  end

  defp copy_type, do: if(Node.alive?(), do: :disc_copies, else: :ram_copies)
  defp storage_option, do: [{copy_type(), [node()]}]

  defp unavailable(reason),
    do:
      {:error,
       Error.new(:unavailable, "Mnesia recovery failed", details: %{reason: inspect(reason)})}
end
