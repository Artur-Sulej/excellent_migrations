defmodule Mix.Tasks.ExcellentMigrations.Migrate do
  @moduledoc """
  Runs `ecto.migrate` task only if no dangerous operations were detected in migrations.

  Otherwise it logs an error for each of them and exits with code 1.

  All migrations are checked, also the ones that were already run. Use config option `start_after` to
  skip them.

  Command line options are passed to `ecto.migrate`. If `--migrations-path` is one of them, only
  migrations from this folder are checked. It can be given many times.
  """
  use Mix.Task
  require Logger

  @shortdoc "Runs `ecto.migrate` if migrations are safe"
  def run(args) do
    case args |> runner_options() |> ExcellentMigrations.Runner.check_migrations() do
      :safe ->
        Mix.Task.run("ecto.migrate", args)

      {:dangerous, dangers} ->
        Enum.each(dangers, fn danger ->
          danger
          |> ExcellentMigrations.MessageGenerator.build_message()
          |> Logger.error()
        end)

        exit({:shutdown, 1})
    end
  end

  # Migrations from these folders will be run, so they have to be checked
  defp runner_options(args) do
    {options, _args, _invalid} = OptionParser.parse(args, switches: [migrations_path: :keep])

    case Keyword.get_values(options, :migrations_path) do
      [] ->
        []

      folders ->
        config = Application.get_all_env(:excellent_migrations)
        config = Keyword.put(config, :migrations_paths, folders)
        [migrations_paths: ExcellentMigrations.FilesFinder.get_migrations_paths(config)]
    end
  end
end
