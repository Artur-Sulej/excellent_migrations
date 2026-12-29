defmodule ExcellentMigrations.FolderPatterns do
  @moduledoc false
  # Reads and matches folders from `migrations_paths`, e.g. `apps/*/priv/migrations`

  # Returns folders relative to the project, with braces replaced by all their alternatives
  def read(patterns) do
    # A regex made of an empty list would match all files
    if is_list(patterns) and patterns != [] and
         Enum.all?(patterns, &(is_binary(&1) and &1 != "")) do
      for pattern <- patterns,
          folder <- expand_braces(pattern),
          do: folder |> normalize() |> validate!()
    else
      raise ArgumentError, error_message(patterns)
    end
  end

  # Tells if a file is in one of the folders. A folder can also be nested in any other folder.
  def matches?(patterns, path), do: String.valid?(path) && Regex.match?(to_regex(patterns), path)

  def error_message(value) do
    """
    invalid :migrations_paths in :excellent_migrations config: #{inspect(value)}

    Expected a list of folders with migrations, e.g.

        config :excellent_migrations, migrations_paths: ["priv/repo/migrations"]
    """
  end

  # The Credo check asks about each file of the project, so the regex is remembered. It depends on
  # the current folder, because absolute paths are changed to relative ones.
  defp to_regex(patterns) do
    key = {__MODULE__, File.cwd!(), patterns}

    with nil <- :persistent_term.get(key, nil) do
      alternatives = patterns |> read() |> Enum.map_join("|", &wildcard_to_regex(&1 <> "/"))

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

    case Regex.compile(wildcard_to_regex(folder <> "/"), "u") do
      {:ok, _regex} when not unclosed_brace? -> folder
      _ -> raise ArgumentError, error_message(folder)
    end
  end
end
