defmodule ExcellentMigrations.DatabaseConfig do
  @moduledoc false

  @engines [:postgres, :mysql, :mariadb]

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

  # They are marked by `AstParser` only to not treat them as safe
  @marked_defaults [:column_added_with_expression_default, :column_added_with_unknown_default]

  def reject_safe_operations(dangers, nil), do: unmark_defaults(dangers)

  def reject_safe_operations(dangers, database) do
    {engine, version} = parse(database)

    dangers
    |> Enum.reject(fn {danger_type, _line} -> safe?(danger_type, engine, version) end)
    |> unmark_defaults()
  end

  defp unmark_defaults(dangers) do
    Enum.map(dangers, fn
      {type, line} when type in @marked_defaults -> {:column_added_with_default, line}
      danger -> danger
    end)
  end

  defp safe?(danger_type, engine, version) do
    case @safe_since[danger_type][engine] do
      nil -> false
      safe_since -> version >= Enum.take(safe_since, length(version))
    end
  end

  defp parse(database) do
    with true <- Keyword.keyword?(database),
         engine when engine in @engines <- Keyword.get(database, :engine),
         {:ok, version} <- parse_version(Keyword.get(database, :version)) do
      {engine, version}
    else
      _ -> raise ArgumentError, error_message(database)
    end
  end

  # Numbers like 160004, taken from `server_version_num` in Postgres, are not supported
  defp parse_version(version) when is_integer(version) and version < 1000, do: {:ok, [version]}

  # Databases report versions with a prefix and a suffix, e.g. "PostgreSQL 16.4 (Debian 16.4-1)" or
  # "10.11.6-MariaDB"
  defp parse_version(version) when is_binary(version) do
    case Regex.run(~r/^(?:PostgreSQL )?(\d{1,3}(?:\.\d+){0,2})(?!\d)/, version) do
      [_, numbers] -> {:ok, numbers |> String.split(".") |> Enum.map(&String.to_integer/1)}
      nil -> :error
    end
  end

  defp parse_version(_version), do: :error

  defp error_message(database) do
    """
    invalid :database in :excellent_migrations config: #{inspect(database)}

    Expected engine to be one of #{inspect(@engines)} and version to be a string or an integer, e.g.

        config :excellent_migrations, database: [engine: :postgres, version: "16.4"]
    """
  end
end
