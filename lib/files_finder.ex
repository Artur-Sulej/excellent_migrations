defmodule ExcellentMigrations.FilesFinder do
  @moduledoc false

  # Both functions take config as an argument, so that tests don't have to change application env.

  def get_migrations_paths(config \\ Application.get_all_env(:excellent_migrations)) do
    config[:migrations_paths]
    |> wildcards()
    |> Enum.flat_map(&Path.wildcard/1)
    |> Enum.uniq()
    |> Enum.filter(&relevant_file?(&1, config))
  end

  def relevant_file?(path, config \\ Application.get_all_env(:excellent_migrations)) do
    !String.starts_with?(path, ["deps/", "_build/"]) &&
      !String.contains?(path, ["/deps/", "/_build/"]) &&
      in_migrations_folder?(path, config[:migrations_paths]) &&
      created_after?(path, config[:start_after])
  end

  # Ecto runs migrations from nested folders too
  defp wildcards(nil), do: ["**/migrations/**/*.exs"]

  defp wildcards(folders) do
    for folder <- folders, prefix <- ["", "**/"] do
      prefix <> normalize(folder) <> "/**/*.exs"
    end
  end

  defp in_migrations_folder?(path, nil), do: String.contains?(path, "migrations/")

  defp in_migrations_folder?(path, folders) do
    Enum.any?(folders, fn folder ->
      folder = normalize(folder) <> "/"
      String.starts_with?(path, folder) || String.contains?(path, "/" <> folder)
    end)
  end

  # Handles e.g. "./priv/repo/migrations/" and absolute paths
  defp normalize(folder) do
    folder
    |> Path.relative_to_cwd()
    |> Path.split()
    |> Enum.reject(&(&1 == "."))
    |> Path.join()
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
