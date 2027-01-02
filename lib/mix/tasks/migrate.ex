defmodule Mix.Tasks.ExcellentMigrations.Migrate do
  @moduledoc """
  Runs `ecto.migrate` task only if no dangerous operations were detected in migrations.

  Otherwise it prints an error for each of them and exits with code 1.

  All migrations are checked, also the ones that were already run. Use config option
  `skip_older_than_days` or `start_after` to skip them. Skipped migrations are still run by
  `ecto.migrate` if they were not run yet.

  Command line options are passed to `ecto.migrate`. If `--migrations-path` is one of them, only
  migrations from this folder are checked. It can be given many times. Other options, e.g. `--repo`,
  don't change what is checked.
  """
  use Mix.Task
  alias ExcellentMigrations.{AgeFilter, FilesFinder, MessageGenerator, Runner}

  @shortdoc "Runs `ecto.migrate` if migrations are safe"
  def run(args) do
    config = Application.get_all_env(:excellent_migrations)
    {paths, skipped_paths} = split_paths(args, config)
    skipped = AgeFilter.count_old(skipped_paths, config)

    case Runner.check_migrations(migrations_paths: paths) do
      :safe ->
        MessageGenerator.print_skipped(skipped)
        Mix.Task.run("ecto.migrate", args)

      {:dangerous, dangers} ->
        to_skip = AgeFilter.count_to_skip(dangers, config)
        MessageGenerator.print_report(dangers, "error", skipped: skipped, to_skip: to_skip)
        exit({:shutdown, 1})
    end
  end

  # Migrations from these folders will be run, so files have to be taken from exactly the same ones
  defp split_paths(args, config) do
    {options, _args, _invalid} = OptionParser.parse(args, switches: [migrations_path: :keep])

    case Keyword.get_values(options, :migrations_path) do
      [] -> FilesFinder.split_migrations_paths(config)
      folders -> FilesFinder.split_paths_from_folders(folders, config)
    end
  end
end
