defmodule ExcellentMigrations.MessageGenerator do
  @moduledoc false
  alias ExcellentMigrations.DangerExplanations

  # Links lead to README of the used version, so that they don't break when README changes.
  @readme_url "https://github.com/Artur-Sulej/excellent_migrations/blob/v#{Mix.Project.config()[:version]}/README.md"

  # Most of so many files are probably old migrations that were already run
  @many_files 10

  # Prints all dangers at once, because `Logger` drops messages above 500 per second
  def print_report(dangers, level, opts \\ []) do
    report = build_report(dangers, level, [local_readme: local_readme()] ++ opts)

    # A quiet shell, e.g. with `MIX_QUIET=1`, prints only errors. Without the report it wouldn't be
    # known why the task failed.
    case Mix.shell() do
      Mix.Shell.Quiet -> Mix.shell().error(report)
      shell -> shell.info(report)
    end
  end

  # Each type of danger is explained once, no matter how many times it was found. Options:
  # - `local_readme` is a path of README
  # - `start_after?` tells if config option `start_after` can be suggested
  def build_report(dangers, level, opts \\ []) do
    types = dangers |> Enum.map(& &1.type) |> Enum.uniq()
    files = dangers |> Enum.uniq_by(& &1.path) |> length()

    [
      Enum.map(types, fn type ->
        build_section(type, Enum.filter(dangers, &(&1.type == type)), level)
      end),
      "Potentially dangerous operations: #{length(dangers)}, files: #{files}\n",
      if(opts[:start_after?] && files >= @many_files,
        do:
          "To skip old migrations, set `start_after` in config: #{@readme_url}#existing-migrations\n",
        else: ""
      ),
      "Some are reported also after the fix, e.g. a column removed in the second deployment.\n",
      "After you make sure that an operation is safe, mark it as safe: #{@readme_url}#assuring-safety",
      if(readme = opts[:local_readme],
        do: "\nYou can also read it offline in #{readme}",
        else: ""
      )
    ]
  end

  # GitHub sets it in each job
  def github_actions?, do: System.get_env("GITHUB_ACTIONS") == "true"

  # Commands that GitHub Actions shows as warnings next to lines of code in a pull request. Paths are
  # absolute, because GitHub makes them relative to the repository, also if the project is in its folder.
  # https://docs.github.com/actions/reference/workflow-commands-for-github-actions
  def build_github_warnings(dangers) do
    for %{type: type, path: path, line: line} <- dangers do
      %{why: why, fix: fix} = DangerExplanations.fetch!(type)

      file =
        path
        |> Path.expand()
        |> escape()
        |> String.replace(":", "%3A")
        |> String.replace(",", "%2C")

      message = escape("#{why}\nFix: #{fix}\nMore: #{build_link(type)}")
      "::warning file=#{file},line=#{line},title=#{build_title(type)}::#{message}\n"
    end
  end

  # For Credo, which shows each danger separately
  def build_message(type) do
    %{why: why, fix: fix} = DangerExplanations.fetch!(type)
    "#{build_title(type)}. #{why} Fix: #{fix} More: #{build_link(type)}"
  end

  def build_link(type), do: "#{@readme_url}##{DangerExplanations.fetch!(type).section}"

  defp build_section(type, dangers, level) do
    %{why: why, fix: fix} = DangerExplanations.fetch!(type)

    [
      "[#{level}] #{build_title(type)}\n",
      "  Why: #{wrap(why)}\n",
      "  Fix: #{wrap(fix)}\n",
      "  More: #{build_link(type)}\n",
      "  Found in:\n",
      Enum.map(dangers, &"    #{&1.path}:#{&1.line}\n"),
      "\n"
    ]
  end

  defp escape(text) do
    text
    |> String.replace("%", "%25")
    |> String.replace("\r", "%0D")
    |> String.replace("\n", "%0A")
  end

  defp build_title(type) do
    type
    |> Atom.to_string()
    |> String.replace("_", " ")
    |> String.capitalize()
  end

  # Breaks lines on spaces, but not inside of code, and aligns them with the text after `Why: `
  defp wrap(text) do
    ~r/`[^`]*`/
    |> Regex.replace(text, &String.replace(&1, " ", "\0"))
    |> String.replace(~r/(.{1,90})(?: |$)/, "\\1\n       ")
    |> String.replace("\0", " ")
    |> String.trim_trailing()
  end

  # It can be read without access to the internet, e.g. by AI tools
  defp local_readme do
    case Mix.Project.deps_paths() do
      %{excellent_migrations: path} -> path |> Path.join("README.md") |> Path.relative_to_cwd()
      _ -> nil
    end
  end
end
