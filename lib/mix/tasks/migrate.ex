defmodule Mix.Tasks.ExcellentMigrations.Migrate do
  @moduledoc """
  Runs `ecto.migrate` task only if no dangerous operations were detected in migrations.

  Otherwise it prints an error for each of them and exits with code 1.

  All migrations are checked, also the ones that were already run. Use config option `start_after` to
  skip them.

  Command line options are passed to `ecto.migrate`. If `--migrations-path` is one of them, only
  migrations from this folder are checked. It can be given many times. Other options, e.g. `--repo`,
  don't change what is checked.
  """
  use Mix.Task
  alias ExcellentMigrations.{FilesFinder, MessageGenerator, Runner}

  @shortdoc "Runs `ecto.migrate` if migrations are safe"
  def run(args) do
    case args |> runner_options() |> Runner.check_migrations() do
      :safe ->
        Mix.Task.run("ecto.migrate", args)

      {:dangerous, dangers} ->
        MessageGenerator.print_report(dangers, "error",
          start_after?: not FilesFinder.start_after?()
        )

        exit({:shutdown, 1})
    end
  end

  # Migrations from these folders will be run, so exactly the same files have to be checked
  defp runner_options(args) do
    {options, _args, _invalid} = OptionParser.parse(args, switches: [migrations_path: :keep])

    case Keyword.get_values(options, :migrations_path) do
      [] ->
        []

      folders ->
        [migrations_paths: FilesFinder.get_paths_from_folders(folders)]
    end
  end
end
