defmodule ExcellentMigrations.Runner do
  @moduledoc """
  This module finds migration files in a project and detects potentially dangerous database
  operations in them.
  """

  alias ExcellentMigrations.{
    DangersDetector,
    FilesFinder
  }

  @type danger_type :: DangersDetector.danger_type()

  @type danger :: %{
          type: danger_type,
          path: String.t(),
          line: integer
        }

  @doc """
  Detects potentially dangerous database operations in database migration files.
  ## Options
    * `:migrations_paths` - optional list of file paths to be checked.
  ## Scope of analysis
    * If `migrations_paths` are given, only these files are analyzed. Application env is not used to
      choose files then.
    * Otherwise all migrations in a project are analyzed, or only the ones from folders set in
      application env `:excellent_migrations, :migrations_paths`.
    * If `:start_after` or `:skip_older_than_days` is set in application env `:excellent_migrations`, older
      ones of them are not analyzed.

  """
  @spec check_migrations(migrations_paths: [String.t()]) :: :safe | {:dangerous, [danger]}
  def check_migrations(opts \\ []) do
    opts
    |> get_migrations_paths()
    |> Task.async_stream(&check_migration/1, timeout: :infinity)
    |> Stream.flat_map(fn {:ok, items} -> items end)
    |> Enum.to_list()
    |> close()
  end

  defp check_migration(path) do
    source_code = File.read!(path)
    ast = Code.string_to_quoted!(source_code)
    dangers = DangersDetector.detect_dangers(ast, source_code, path: path)
    build_result(dangers, path)
  end

  defp get_migrations_paths(opts) do
    opts
    |> Keyword.get_lazy(:migrations_paths, &FilesFinder.get_migrations_paths/0)
    |> Enum.sort()
  end

  defp build_result(dangers, path) do
    Enum.map(dangers, fn {type, line} ->
      %{
        type: type,
        path: path,
        line: line
      }
    end)
  end

  defp close([]), do: :safe
  defp close(dangers), do: {:dangerous, dangers}
end
