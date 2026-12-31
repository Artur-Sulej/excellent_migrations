defmodule Mix.Tasks.ExcellentMigrations.CheckSafety do
  @moduledoc """
  Runs analysis on database migration files and detects potentially dangerous operations.

  It prints a warning for each of them and exits with code 1 if there are any.

  ## Command line options
    * `--paths` - paths of files to check, separated with commas. By default migrations from the whole
      project are checked. See README for config options.
    * `--format github` - additionally prints commands that make GitHub show warnings next to lines of
      code in a pull request. It's turned on automatically in GitHub Actions.
  """
  use Mix.Task
  alias ExcellentMigrations.{FilesFinder, MessageGenerator, Runner}

  @shortdoc "Detects potentially dangerous operations in DB migrations"
  def run(args) do
    {parsed, _args, _invalid} =
      OptionParser.parse(args, strict: [paths: :string, format: :string])

    if parsed[:format] not in [nil, "github"],
      do: Mix.raise("Unknown format: #{parsed[:format]}. The only supported one is github.")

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

        # GitHub reads them also from standard error, and the report can be still saved without them,
        # e.g. to be posted as a comment
        if parsed[:format] == "github" or MessageGenerator.github_actions?(),
          do: IO.write(:stderr, MessageGenerator.build_github_warnings(dangers))

        exit({:shutdown, 1})
    end
  end
end
