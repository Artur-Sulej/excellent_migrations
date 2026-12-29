defmodule Mix.Tasks.ExcellentMigrations.CheckSafety do
  @moduledoc """
  Runs analysis on database migration files and detects potentially dangerous operations.

  It prints a warning for each of them and exits with code 1 if there are any.

  ## Command line options
    * `--paths` - paths of files to check, separated with commas. By default migrations from the whole
      project are checked. See README for config options.
  """
  use Mix.Task
  alias ExcellentMigrations.{FilesFinder, MessageGenerator, Runner}

  @shortdoc "Detects potentially dangerous operations in DB migrations"
  def run(args) do
    {parsed, _args, _invalid} = OptionParser.parse(args, strict: [paths: :string])

    params =
      case Keyword.get(parsed, :paths) do
        nil -> []
        paths -> [migrations_paths: String.split(paths, ",")]
      end

    case Runner.check_migrations(params) do
      :safe ->
        Mix.shell().info("No dangerous operations detected in migrations.")

      {:dangerous, dangers} ->
        # Option `--paths` has priority over `start_after`
        start_after? = params == [] and not FilesFinder.start_after?()
        MessageGenerator.print_report(dangers, "warning", start_after?: start_after?)
        exit({:shutdown, 1})
    end
  end
end
