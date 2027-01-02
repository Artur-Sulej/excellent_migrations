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
  alias ExcellentMigrations.{AgeFilter, FilesFinder, MessageGenerator, Runner}

  @shortdoc "Detects potentially dangerous operations in DB migrations"
  def run(args) do
    {parsed, _args, _invalid} =
      OptionParser.parse(args, strict: [paths: :string, format: :string])

    if parsed[:format] not in [nil, "github"],
      do: Mix.raise("Unknown format: #{parsed[:format]}. The only supported one is github.")

    config = Application.get_all_env(:excellent_migrations)

    # Files from option `--paths` are always checked, no matter how old they are
    {paths, skipped_paths} =
      case Keyword.get(parsed, :paths) do
        nil -> FilesFinder.split_migrations_paths(config)
        paths -> {String.split(paths, ","), []}
      end

    skipped = AgeFilter.count_old(skipped_paths, config)

    case Runner.check_migrations(migrations_paths: paths) do
      :safe ->
        Mix.shell().info("No dangerous operations detected in migrations.")
        MessageGenerator.print_skipped(skipped)

      {:dangerous, dangers} ->
        # Options from config don't change what is checked with `--paths`
        to_skip = if parsed[:paths], do: {0, nil}, else: AgeFilter.count_to_skip(dangers, config)
        MessageGenerator.print_report(dangers, "warning", skipped: skipped, to_skip: to_skip)

        # GitHub reads them also from standard error, and the report can be still saved without them,
        # e.g. to be posted as a comment
        if parsed[:format] == "github" or MessageGenerator.github_actions?(),
          do: IO.write(:stderr, MessageGenerator.build_github_warnings(dangers))

        exit({:shutdown, 1})
    end
  end
end
