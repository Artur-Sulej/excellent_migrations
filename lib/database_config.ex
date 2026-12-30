defmodule ExcellentMigrations.DatabaseConfig do
  @moduledoc false

  @engines [:postgres, :mysql, :mariadb]

  # MariaDB uses the driver of MySQL, so it has to be configured
  @drivers [{Postgrex, :postgres}, {MyXQL, :mysql}]

  # Unless an older version is configured, a newer one is assumed. All of these are years old.
  @safe_since %{
    column_added_with_default: %{
      postgres: [11, 0, 0],
      mysql: [8, 0, 12],
      mariadb: [10, 3, 2]
    },
    # MySQL copies the table for each default like `(JSON_OBJECT())`
    column_added_with_expression_default: %{
      postgres: [11, 0, 0],
      mariadb: [10, 3, 2]
    }
  }

  # MySQL and MariaDB don't block writes when an index is added, and they have neither `jsonb` nor
  # `VALIDATE CONSTRAINT`. The only exception is an index on an expression in MySQL. They also don't
  # run migrations in a transaction, so locks are released right after each operation.
  @postgres_specific [
    :constraint_validated_in_same_migration,
    :index_concurrently_with_other_changes,
    :index_concurrently_without_disable_ddl_transaction,
    :index_concurrently_without_disable_migration_lock,
    :index_not_concurrently,
    :json_column_added,
    :query_while_table_locked
  ]

  # They are marked by `AstParser` only to tell which of them are safe
  @marked %{
    column_added_with_expression_default: :column_added_with_default,
    column_added_with_unknown_default: :column_added_with_default,
    expression_index_not_concurrently: :index_not_concurrently
  }

  def reject_safe_operations(dangers, config, driver_loaded? \\ &Code.ensure_loaded?/1) do
    {engine, version} = read(config, driver_loaded?)

    dangers
    |> Enum.reject(fn {danger_type, _line} -> safe?(danger_type, engine, version) end)
    |> Enum.map(fn {danger_type, line} -> {Map.get(@marked, danger_type, danger_type), line} end)
  end

  defp safe?(danger_type, engine, _version) when danger_type in @postgres_specific,
    do: engine in [:mysql, :mariadb]

  # MariaDB doesn't support such indexes
  defp safe?(:expression_index_not_concurrently, engine, _version), do: engine == :mariadb

  defp safe?(:column_added_with_default, nil, nil), do: true

  defp safe?(danger_type, engine, version) do
    case @safe_since[danger_type][engine] do
      nil -> false
      safe_since -> version == nil or version >= Enum.take(safe_since, length(version))
    end
  end

  defp read(nil, driver_loaded?), do: {detect_engine(driver_loaded?), nil}

  defp read(config, driver_loaded?) do
    with true <- Keyword.keyword?(config),
         [] <- Keyword.keys(config) -- [:engine, :version],
         {:ok, version} <- read_version(config[:version]),
         engine = config[:engine] || detect_engine(driver_loaded?),
         true <- engine in @engines or (engine == nil and version == nil) do
      {engine, version}
    else
      _ -> raise ArgumentError, error_message(config)
    end
  end

  defp detect_engine(driver_loaded?) do
    case Enum.filter(@drivers, fn {driver, _engine} -> driver_loaded?.(driver) end) do
      [{_driver, engine}] -> engine
      _none_or_many -> nil
    end
  end

  defp read_version(nil), do: {:ok, nil}

  # Numbers like 160004, taken from `server_version_num` in Postgres, are not supported
  defp read_version(version) when is_integer(version) and version < 1000, do: {:ok, [version]}

  # Databases report versions with a prefix and a suffix, e.g. "PostgreSQL 16.4 (Debian 16.4-1)" or
  # "10.11.6-MariaDB"
  defp read_version(version) when is_binary(version) do
    case Regex.run(~r/^(?:PostgreSQL )?(\d{1,3}(?:\.\d+){0,2})(?!\d)/, version) do
      [_, numbers] -> {:ok, numbers |> String.split(".") |> Enum.map(&String.to_integer/1)}
      nil -> :error
    end
  end

  defp read_version(_version), do: :error

  defp error_message(config) do
    """
    invalid :database in :excellent_migrations config: #{inspect(config)}

    Expected engine to be one of #{inspect(@engines)} and version to be a string or an integer, e.g.

        config :excellent_migrations, database: [engine: :postgres, version: "16.4"]

    Without an engine it's detected from the installed driver, but exactly one of `postgrex` and
    `myxql` has to be installed in the current Mix environment.
    """
  end
end
