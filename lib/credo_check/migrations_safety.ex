if Code.ensure_loaded?(Credo.Check) do
  defmodule ExcellentMigrations.CredoCheck.MigrationsSafety do
    @moduledoc """
    Custom Credo check to be used in `.credo.exs` file.
    """

    alias ExcellentMigrations.{
      AgeFilter,
      DangersDetector,
      FilesFinder,
      MessageGenerator
    }

    use Credo.Check,
      base_priority: :high,
      category: :warning,
      explanations: [
        check: """
        Checks if database migrations contain potentially dangerous operations. They can block a table
        for a long time or break running instances of the application.

        Each issue tells why the operation is dangerous and how to fix it, with a link to examples in
        README. The same README is in the folder of the dependency, `excellent_migrations/README.md`.

        Some operations are reported also after the fix, e.g. a column removed in the second
        deployment. After you make sure that an operation is safe, mark it with a comment that has the
        name of the danger, e.g. for "Column removed":

            # excellent_migrations:safety-assured-for-next-line column_removed
            remove :size
        """
      ]

    # Formats for people. Others are read by tools, which may not expect anything else.
    @readable_formats [nil, "oneline"]

    @doc false
    def run_on_all_source_files(exec, source_files, params) do
      result = super(exec, source_files, params)
      if printed_for_people?(exec), do: suggest_skipping(exec, source_files)
      result
    end

    @doc false
    def run(source_file, params \\ []) do
      if FilesFinder.relevant_file?(source_file.filename) do
        detect_dangers(source_file, params)
      else
        []
      end
    end

    defp detect_dangers(source_file, params) do
      issue_meta = IssueMeta.for(source_file, params)
      ast = SourceFile.ast(source_file)
      source_code = SourceFile.source(source_file)
      dangers = DangersDetector.detect_dangers(ast, source_code, path: source_file.filename)

      if MessageGenerator.github_actions?() and not filtered_later?(source_code) and
           not credo_prints_github_warnings?(),
         do: print_github_warnings(dangers, source_file.filename)

      Enum.map(dangers, fn {type, line} -> build_issue(type, line, issue_meta) end)
    end

    # Other fields of `exec` are different in Credo 1.8. Editors use standard input to check single files,
    # so there it would be printed each time.
    defp printed_for_people?(%{cli_options: %{command: "diff"}}), do: false

    defp printed_for_people?(%{cli_options: %{switches: switches}}),
      do: switches[:format] in @readable_formats and switches[:read_from_stdin] != true

    defp printed_for_people?(_exec), do: false

    # Issues are about single files, so it's printed once after all of them are checked
    defp suggest_skipping(exec, source_files) do
      dangerous =
        for %{check: __MODULE__, filename: path} <- Execution.get_issues(exec),
            into: MapSet.new(),
            do: path

      dangers =
        for %{filename: path} = source_file <- source_files,
            path in dangerous,
            not filtered_later?(SourceFile.source(source_file)),
            do: %{path: path}

      if dangers != [] do
        config = Application.get_all_env(:excellent_migrations)

        suggestion =
          dangers |> AgeFilter.count_to_skip(config) |> MessageGenerator.build_suggestion()

        IO.write(:stderr, suggestion)
      end
    end

    # Action `setup-beam` makes GitHub show issues of Credo next to lines of code, but only if they fit
    # in one line. Standard output can't be used, because it may be e.g. JSON.
    defp print_github_warnings(dangers, path) do
      warnings =
        for({type, line} <- dangers, do: %{type: type, line: line, path: path})
        |> MessageGenerator.build_github_warnings()

      IO.write(:stderr, warnings)
    end

    # Credo 1.8 has its own format for GitHub, so each warning would be shown twice. Older versions accept
    # any name of a format and use the default one.
    defp credo_prints_github_warnings? do
      {options, _args, _invalid} = OptionParser.parse(System.argv(), switches: [format: :string])

      options[:format] == "github" and
        Code.ensure_loaded?(Credo.CLI.Command.Suggest.Output.GitHub)
    end

    # Credo hides some issues after the check: with its own comments and in `mix credo diff`
    defp filtered_later?(source_code),
      do: source_code =~ ~r/#\s*credo:disable/ or "diff" in System.argv()

    defp build_issue(danger_type, line, issue_meta) do
      format_issue(
        issue_meta,
        message: MessageGenerator.build_message(danger_type),
        line_no: line
      )
    end
  end
end
