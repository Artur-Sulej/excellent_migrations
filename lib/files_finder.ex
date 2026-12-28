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
  defp find_files(nil), do: search("migrations/**/*.exs")

  defp find_files(folders) do
    missing =
      Enum.reject(
        folders,
        &(&1 |> normalize() |> search() |> Enum.any?(fn path -> File.dir?(path) end))
      )

    # Otherwise it would be reported as no dangers
    if missing == folders,
      do: raise(ArgumentError, "folders don't exist, " <> error_message(folders))

    for folder <- missing do
      Logger.warning("Folder #{folder} doesn't exist. Check :migrations_paths in config.")
    end

    Enum.flat_map(folders, &search(normalize(&1) <> "/**/*.exs"))
  end

  # The same as `Path.wildcard("**/" <> pattern)`, but doesn't waste time on dependencies
  defp search(pattern) do
    folders =
      "*" |> Path.wildcard() |> Enum.filter(&(File.dir?(&1) and &1 not in ["deps", "_build"]))

    Path.wildcard(pattern) ++ Enum.flat_map(folders, &Path.wildcard("#{&1}/**/#{pattern}"))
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
