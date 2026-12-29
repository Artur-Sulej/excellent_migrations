defmodule ExcellentMigrations.FilesFinder do
  @moduledoc false
  require Logger

  # These folders don't have migrations of the project, and walking through them takes most of the time
  @skipped_folders ["_build", "deps", "node_modules"]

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

  # The Credo check finds files itself, so here folders are matched only by names
  def relevant_file?(path, config \\ Application.get_all_env(:excellent_migrations)) do
    in_migrations_folder?(path, config[:migrations_paths]) && !skipped?(path) &&
      created_after?(path, config[:start_after])
  end

  defp in_migrations_folder?(path, nil), do: String.contains?(path, "migrations/")

  defp in_migrations_folder?(path, folders),
    do: String.valid?(path) && Regex.match?(folders_regex(folders), path)

  defp skipped?(path), do: path |> Path.split() |> Enum.any?(&(&1 in @skipped_folders))

  # Returns all folders and `.exs` files, apart from hidden ones, like `Path.wildcard/1` does.
  # `parents` are used to not follow symbolic links that make a loop.
  defp walk(folder, parents \\ []) do
    parents = [folder_id(folder) | parents]

    for name <- list_names(folder), reduce: {[], []} do
      {folders, files} ->
        path = if folder == ".", do: name, else: folder <> "/" <> name

        cond do
          File.dir?(path, [:raw]) ->
            {nested_folders, nested_files} =
              if folder_id(path) in parents, do: {[], []}, else: walk(path, parents)

            {[path | nested_folders ++ folders], nested_files ++ files}

          String.ends_with?(name, ".exs") ->
            {folders, [path | files]}

          true ->
            {folders, files}
        end
    end
  end

  defp folder_id(folder) do
    case File.stat(folder) do
      # In Windows inode is always 0
      {:ok, %{inode: inode, major_device: device}} when inode != 0 -> {device, inode}
      _ -> folder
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
    folders = read_folders(config)

    # `walk/1` doesn't find folders that are hidden or outside of the project
    not_walked =
      Enum.reject(folders, fn folder ->
        Enum.any?(project_folders, &in_migrations_folder?(&1 <> "/", [folder]))
      end)

    missing = Enum.reject(not_walked, &folder_exists?/1)

    # Otherwise it would be reported as no dangers
    if missing == folders do
      raise ArgumentError, "folders don't exist or are in dependencies, " <> error_message(config)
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

  # The Credo check asks about each file of the project, so the result is remembered. It depends on the
  # current folder, because absolute paths are changed to relative ones.
  defp folders_regex(folders) do
    key = {__MODULE__, File.cwd!(), folders}

    with nil <- :persistent_term.get(key, nil) do
      alternatives =
        folders |> read_folders() |> Enum.map_join("|", &wildcard_to_regex(&1 <> "/"))

      regex = Regex.compile!("(^|/)(?:#{alternatives})", "u")
      :persistent_term.put(key, regex)
      regex
    end
  end

  # Works the same way as `Path.wildcard/1`
  defp wildcard_to_regex(wildcard) do
    ~r/\*\*\/|\*+|\?|\[[^\]]*\]|[^*?\[]+|./u
    |> Regex.scan(wildcard)
    |> Enum.map_join(fn
      # It also matches if there are no folders in its place
      ["**/"] -> "(?:.*/)?"
      ["*" <> _] -> "[^/]*"
      ["?"] -> "[^/]"
      ["[" <> characters] -> "[" <> String.replace(characters, ["^", "\\"], &("\\" <> &1))
      [text] -> Regex.escape(text)
    end)
  end

  # Handles e.g. "./priv/repo/migrations/" and absolute paths
  defp normalize(folder) do
    # Elixir 1.11 doesn't make the path of the project itself relative
    folder = if Path.expand(folder) == File.cwd!(), do: ".", else: folder

    folder
    |> Path.relative_to_cwd()
    |> Path.split()
    |> Enum.reject(&(&1 == "."))
    |> case do
      [] -> raise ArgumentError, error_message(folder)
      # Nested folders are always included. With `**` at the end the folder itself would be skipped.
      segments -> segments |> Path.join() |> String.replace(~r/(\/\*\*)+$/, "")
    end
  end

  defp read_folders(folders) do
    if is_list(folders) and Enum.all?(folders, &(is_binary(&1) and &1 != "")) do
      for folder <- folders,
          folder <- expand_braces(folder),
          do: folder |> normalize() |> validate!()
    else
      raise ArgumentError, error_message(folders)
    end
  end

  # Rewrites `{a,b/c}/migrations` as `a/migrations` and `b/c/migrations`. `Path.wildcard/1` doesn't
  # support braces with a slash.
  defp expand_braces(folder) do
    case Regex.run(~r/^(.*?)\{([^{}]*)\}(.*)$/u, folder) do
      [_, before, alternatives, rest] ->
        alternatives |> String.split(",") |> Enum.flat_map(&expand_braces(before <> &1 <> rest))

      nil ->
        [folder]
    end
  end

  # E.g. `[z-a]` is not a valid set of characters and `{a,b` has no closing brace
  defp validate!(folder) do
    unclosed_brace? = folder |> String.replace(~r/\[[^\]]*\]/, "") |> String.contains?("{")

    case Regex.compile(wildcard_to_regex(folder), "u") do
      {:ok, _regex} when not unclosed_brace? -> folder
      _ -> raise ArgumentError, error_message(folder)
    end
  end

  defp error_message(value) do
    """
    invalid :migrations_paths in :excellent_migrations config: #{inspect(value)}

    Expected a list of folders with migrations, e.g.

        config :excellent_migrations, migrations_paths: ["priv/repo/migrations"]
    """
  end

  defp created_after?(_path, start_after) when start_after in [nil, false, ""], do: true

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
