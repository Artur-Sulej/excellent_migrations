defmodule ExcellentMigrations.FilesFinder do
  @moduledoc false
  require Logger

  # Both functions take config as an argument, so that tests don't have to change application env.

  def get_migrations_paths(config \\ Application.get_all_env(:excellent_migrations)) do
    config[:migrations_paths]
    |> validate!()
    |> find_files()
    |> Enum.uniq()
    |> Enum.filter(&relevant_file?(&1, config))
  end

  def relevant_file?(path, config \\ Application.get_all_env(:excellent_migrations)) do
    !String.starts_with?(path, ["deps/", "_build/"]) &&
      !String.contains?(path, ["/deps/", "/_build/"]) &&
      in_migrations_folder?(path, validate!(config[:migrations_paths])) &&
      created_after?(path, config[:start_after])
  end

  # Ecto runs migrations from nested folders too
  defp find_files(nil), do: Path.wildcard("**/migrations/**/*.exs")
  defp find_files(folders), do: Enum.flat_map(folders, &find_files_in_folder/1)

  defp find_files_in_folder(folder) do
    pattern = normalize(folder) <> "/**/*.exs"
    files = Path.wildcard(pattern) ++ Path.wildcard("**/" <> pattern)

    if files == [] do
      Logger.warning("No migrations found in #{folder}. Check :migrations_paths in config.")
    end

    files
  end

  defp in_migrations_folder?(path, nil), do: String.contains?(path, "migrations/")

  defp in_migrations_folder?(path, folders) do
    Enum.any?(folders, fn folder ->
      Regex.match?(~r/(^|\/)#{wildcard_to_regex(normalize(folder))}\//u, path)
    end)
  end

  # The Credo check gets paths of files, so it needs to match them the same way as `Path.wildcard/1`
  defp wildcard_to_regex(wildcard) do
    ~r/\*\*|\*|\?|\[[^\]]*\]|\{[^}]*\}|[^*?\[{]+|./u
    |> Regex.scan(wildcard)
    |> Enum.map_join(fn
      ["**"] -> ".*"
      ["*"] -> "[^/]*"
      ["?"] -> "[^/]"
      ["[" <> _ = characters] -> characters
      ["{" <> alternatives] -> alternatives_to_regex(alternatives)
      [text] -> Regex.escape(text)
    end)
  end

  defp alternatives_to_regex(alternatives) do
    regex =
      alternatives
      |> String.trim_trailing("}")
      |> String.split(",")
      |> Enum.map_join("|", &wildcard_to_regex/1)

    "(?:#{regex})"
  end

  # Handles e.g. "./priv/repo/migrations/" and absolute paths
  defp normalize(folder) do
    folder
    |> Path.relative_to_cwd()
    |> Path.split()
    |> Enum.reject(&(&1 == "."))
    |> case do
      [] -> raise ArgumentError, error_message(folder)
      segments -> Path.join(segments)
    end
  end

  defp validate!(nil), do: nil

  defp validate!(folders) do
    if is_list(folders) and Enum.all?(folders, &(is_binary(&1) and &1 != "")) do
      folders
    else
      raise ArgumentError, error_message(folders)
    end
  end

  defp error_message(value) do
    """
    invalid :migrations_paths in :excellent_migrations config: #{inspect(value)}

    Expected a list of folders with migrations, e.g.

        config :excellent_migrations, migrations_paths: ["priv/repo/migrations"]
    """
  end

  defp created_after?(_path, nil), do: true

  # Strings are compared, so `start_after` can also be shorter than a timestamp, e.g. "20191026".
  # Files without a timestamp are not migrations and Ecto doesn't run them.
  defp created_after?(path, start_after) do
    case Regex.run(~r/^\d+(?=_)/, Path.basename(path)) do
      [timestamp] -> timestamp > start_after
      nil -> false
    end
  end
end
