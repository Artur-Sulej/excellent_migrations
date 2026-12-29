defmodule ExcellentMigrations.FilesFinder do
  @moduledoc false
  require Logger
  alias ExcellentMigrations.FolderPatterns

  # These folders don't have migrations of the project, and walking them takes most of the time
  @skipped_folders ["_build", "deps", "node_modules"]

  @no_start_after [nil, false, ""]

  # All functions take config as an argument, so that tests don't have to change application env.

  def get_migrations_paths(config \\ Application.get_all_env(:excellent_migrations)) do
    {folders, files} = walk(".")

    files
    |> find_in_folders(folders, config[:migrations_paths])
    |> Enum.filter(&created_after?(&1, config[:start_after]))
    |> Enum.uniq()
    |> Enum.sort()
  end

  # Finds files in the same way as Ecto does for its option `--migrations-path`. Unlike in config,
  # folders are exact paths, so they can also be dependencies or the project itself.
  def get_paths_from_folders(folders, config \\ Application.get_all_env(:excellent_migrations)) do
    folders
    |> Enum.flat_map(&Path.wildcard(Path.join(&1, "**/*.exs")))
    |> Enum.uniq()
    |> Enum.filter(&created_after?(&1, config[:start_after]))
  end

  # Tells if config option `start_after` is used
  def start_after?(config \\ Application.get_all_env(:excellent_migrations)),
    do: config[:start_after] not in @no_start_after

  # The Credo check finds files itself, so here folders are matched only by names
  def relevant_file?(path, config \\ Application.get_all_env(:excellent_migrations)) do
    in_migrations_folder?(path, config[:migrations_paths]) && !skipped?(path) &&
      created_after?(path, config[:start_after])
  end

  defp in_migrations_folder?(path, nil), do: String.contains?(path, "migrations/")

  defp in_migrations_folder?(path, patterns), do: FolderPatterns.matches?(patterns, path)

  defp skipped?(path), do: path |> Path.split() |> Enum.any?(&(&1 in @skipped_folders))

  # Returns all folders and `.exs` files, apart from hidden ones, like `Path.wildcard/1` does.
  # `parents` are used to not follow symbolic links that make a loop.
  defp walk(folder, parents \\ []) do
    parents = [folder_id(folder, parents) | parents]

    for name <- list_names(folder), reduce: {[], []} do
      {folders, files} ->
        path = if folder == ".", do: name, else: folder <> "/" <> name

        cond do
          File.dir?(path, [:raw]) ->
            {nested_folders, nested_files} =
              if folder_id(path, parents) in parents, do: {[], []}, else: walk(path, parents)

            {[path | nested_folders ++ folders], nested_files ++ files}

          String.ends_with?(name, ".exs") ->
            {folders, [path | files]}

          true ->
            {folders, files}
        end
    end
  end

  defp folder_id(folder, parents) do
    case File.stat(folder) do
      {:ok, %{inode: inode, major_device: device}} when inode != 0 ->
        {device, inode}

      # In Windows inode is always 0, so it's the path without symbolic links, also in its parent
      _ ->
        case parents do
          [parent | _] when is_binary(parent) -> folder |> Path.basename() |> Path.expand(parent)
          _ -> Path.expand(folder)
        end
        |> follow_links()
    end
  end

  defp follow_links(path) do
    case File.read_link(path) do
      {:ok, target} -> target |> Path.expand(Path.dirname(path)) |> follow_links()
      {:error, _reason} -> path
    end
  end

  defp list_names(folder) do
    case File.ls(folder) do
      {:ok, names} ->
        Enum.reject(names, &(&1 in @skipped_folders or String.starts_with?(&1, ".")))

      {:error, _reason} ->
        []
    end
  end

  # Ecto runs migrations from nested folders too
  defp find_in_folders(files, _project_folders, nil),
    do: Enum.filter(files, &String.contains?("/" <> &1, "/migrations/"))

  defp find_in_folders(files, project_folders, config) do
    folders = FolderPatterns.read(config)

    # `walk/1` doesn't find folders that are hidden or outside of the project
    not_walked =
      Enum.reject(folders, fn folder ->
        Enum.any?(project_folders, &in_migrations_folder?(&1 <> "/", [folder]))
      end)

    missing = Enum.reject(not_walked, &folder_exists?/1)

    # Otherwise it would be reported as no dangers
    if missing == folders do
      raise ArgumentError,
            "folders don't exist or are in dependencies, " <> FolderPatterns.error_message(config)
    end

    for folder <- missing do
      Logger.warning(
        "Folder #{folder} doesn't exist or is in a dependency. Check :migrations_paths in config."
      )
    end

    other_files =
      not_walked |> Enum.flat_map(&Path.wildcard(&1 <> "/**/*.exs")) |> Enum.reject(&skipped?/1)

    other_files ++ Enum.filter(files, &in_migrations_folder?(&1, config))
  end

  defp folder_exists?(folder),
    do: folder |> Path.wildcard() |> Enum.any?(&(File.dir?(&1) and not skipped?(&1)))

  defp created_after?(_path, start_after) when start_after in @no_start_after, do: true

  defp created_after?(path, start_after) when is_integer(start_after),
    do: created_after?(path, Integer.to_string(start_after))

  # Strings are compared, so `start_after` can also be shorter than a timestamp, e.g. "20191026".
  # Files without a timestamp are not migrations and Ecto doesn't run them.
  defp created_after?(path, start_after) do
    # Any text that doesn't start with a digit is greater than all timestamps, so it would skip all files
    if not is_binary(start_after) or not Regex.match?(~r/^\d/, start_after) do
      raise ArgumentError,
            "invalid :start_after in :excellent_migrations config: #{inspect(start_after)}, " <>
              "expected a timestamp, e.g. \"20191026080101\""
    end

    case Regex.run(~r/^\d+(?=_)/, Path.basename(path)) do
      [timestamp] -> timestamp > start_after
      nil -> false
    end
  end
end
