defmodule ExcellentMigrations.MessageGeneratorTest do
  use ExUnit.Case, async: true
  import ExUnit.CaptureIO
  alias ExcellentMigrations.{DangerExplanations, MessageGenerator}

  @readme File.read!("README.md")
  @version Mix.Project.config()[:version]

  test "explains each type of danger once and lists its places" do
    dangers = [
      %{type: :column_renamed, path: "priv/b.exs", line: 4},
      %{type: :json_column_added, path: "priv/a.exs", line: 7},
      %{type: :column_renamed, path: "priv/a.exs", line: 5}
    ]

    readme = "https://github.com/Artur-Sulej/excellent_migrations/blob/v#{@version}/README.md"

    assert """
           [warning] Column renamed
             Why: Queries fail in running instances of the application that use the old name.
             Fix: Don't rename the column. Rename only the field in the Ecto schema and add
                  `source: :old_name` to it. Renaming the column itself takes several deployments.
             More: #{readme}#renaming-a-column
             Found in:
               priv/b.exs:4
               priv/a.exs:5

           [warning] Json column added
             Why: In Postgres, type `json` has no equality operator, so queries with `SELECT DISTINCT` can
                  fail.
             Fix: Use `:jsonb`.
             More: #{readme}#adding-a-json-column
             Found in:
               priv/a.exs:7

           Potentially dangerous operations: 3, files: 2
           Some are reported also after the fix, e.g. a column removed in the second deployment.
           After you make sure that an operation is safe, mark it as safe: #{readme}#assuring-safety
           You can also read it offline in deps/excellent_migrations/README.md\
           """ ==
             dangers
             |> MessageGenerator.build_report("warning",
               local_readme: "deps/excellent_migrations/README.md"
             )
             |> IO.iodata_to_binary()
  end

  test "tells about old migrations" do
    build_report = fn opts ->
      [%{type: :column_removed, path: "a.exs", line: 1}]
      |> MessageGenerator.build_report("warning", opts)
      |> IO.iodata_to_binary()
    end

    assert build_report.(skipped: {95, 90}) =~
             "files: 1\nSkipped 95 migrations older than 90 days.\nSome are"

    assert build_report.(skipped: {1, 1}) =~ "\nSkipped 1 migration older than 1 day.\n"

    assert build_report.(skipped: {0, nil}, to_skip: {1, 30}) =~
             "files: 1\nDangerous migrations older than 30 days: 1. If they were already run, you can skip " <>
               "them with `skip_older_than_days` in config: https://github.com/Artur-Sulej/" <>
               "excellent_migrations/blob/v#{@version}/README.md#existing-migrations\nSome are"

    for opts <- [[], [skipped: {0, 90}, to_skip: {0, 30}]],
        do: assert(build_report.(opts) =~ "files: 1\nSome are")

    assert "existing-migrations" in readme_anchors()
  end

  test "README has a real example of a report" do
    report =
      for path <- [
            "priv/repo/migrations/20211024133705_create_index_on_veggies.exs:4",
            "priv/repo/migrations/20211026080012_create_index_on_recipes.exs:7"
          ] do
        [path, line] = String.split(path, ":")
        %{type: :index_not_concurrently, path: path, line: line}
      end
      |> MessageGenerator.build_report("warning",
        local_readme: "deps/excellent_migrations/README.md",
        to_skip: {2, 30}
      )
      |> IO.iodata_to_binary()

    assert @readme =~ "```\n#{report}\n```"
  end

  test "builds warnings for GitHub Actions" do
    dangers = [
      %{type: :json_column_added, path: "priv/repo/migrations/1_a.exs", line: 7},
      %{type: :column_renamed, path: "100%, C:\r\n/1_b.exs", line: 1}
    ]

    [first, second] = MessageGenerator.build_github_warnings(dangers)

    # Absolute paths in Windows have a colon, which has to be escaped too
    folder = File.cwd!() |> String.replace(":", "%3A")

    assert first ==
             "::warning file=#{folder}/priv/repo/migrations/1_a.exs,line=7,title=Json column added::" <>
               "In Postgres, type `json` has no equality operator, so queries with `SELECT DISTINCT` can " <>
               "fail.%0AFix: Use `:jsonb`.%0AMore: https://github.com/Artur-Sulej/excellent_migrations/" <>
               "blob/v#{@version}/README.md#adding-a-json-column\n"

    assert second =~
             "::warning file=#{folder}/100%25%2C C%3A%0D%0A/1_b.exs,line=1,title=Column renamed::Queries"

    # A new line would end the command
    for type <- danger_types() do
      [warning] = MessageGenerator.build_github_warnings([%{type: type, path: "a.exs", line: 1}])
      assert [_, ""] = String.split(warning, "\n")
    end
  end

  test "builds a message in one line" do
    assert "Json column added. In Postgres, type `json` has no equality operator, so queries with " <>
             "`SELECT DISTINCT` can fail. Fix: Use `:jsonb`. More: https://github.com/Artur-Sulej/" <>
             "excellent_migrations/blob/v#{@version}/README.md#adding-a-json-column" ==
             MessageGenerator.build_message(:json_column_added)
  end

  test "prints all dangers" do
    dangers = for line <- 1..600, do: %{type: :column_removed, path: "a.exs", line: line}
    output = capture_io(fn -> MessageGenerator.print_report(dangers, "error") end)

    assert output =~ "[error] Column removed\n"
    assert 600 == ~r/^    a\.exs:\d+$/m |> Regex.scan(output) |> length()
    assert output =~ "Potentially dangerous operations: 600, files: 1\n"
  end

  test "each danger has a reason, a fix and a link to an existing README section" do
    assert length(danger_types()) == 28

    for type <- danger_types() do
      %{why: why, fix: fix, section: section} = DangerExplanations.fetch!(type)

      for text <- [why, fix] do
        assert text =~ ~r/^[A-Z`].*\.$/, "#{type}: #{text}"
        # An odd number means that a code snippet is not closed
        assert text |> String.graphemes() |> Enum.count(&(&1 == "`")) |> rem(2) == 0, text
      end

      assert section in readme_anchors(), "#{type} links to a missing section ##{section}"
    end
  end

  test "code snippets are not broken into lines" do
    for type <- danger_types() do
      report =
        [%{type: type, path: "a.exs", line: 1}]
        |> MessageGenerator.build_report("warning")
        |> IO.iodata_to_binary()

      %{why: why, fix: fix} = DangerExplanations.fetch!(type)

      for [snippet] <- Regex.scan(~r/`[^`]*`/, why <> fix), do: assert(report =~ snippet)
    end
  end

  defp danger_types do
    [_, list] = String.split(@readme, "Possible operation types are:\n\n")

    ~r/^\* `(\w+)`$/m
    |> Regex.scan(list, capture: :all_but_first)
    |> Enum.map(fn [type] -> String.to_atom(type) end)
  end

  # The same way as GitHub does it
  defp readme_anchors do
    ~r/^\#{2,3} (.+)$/m
    |> Regex.scan(@readme, capture: :all_but_first)
    |> Enum.map(fn [heading] ->
      heading
      |> String.downcase()
      |> String.replace(~r/[^\w\- ]/, "")
      |> String.replace(" ", "-")
    end)
  end
end
