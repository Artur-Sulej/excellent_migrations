Application.ensure_all_started(:credo)

defmodule ExcellentMigrations.CredoCheck.MigrationsSafetyTest do
  # It changes config of the library, which other tests use too
  use Credo.Test.Case, async: false
  import ExUnit.CaptureIO
  alias Credo.Execution
  alias ExcellentMigrations.CredoCheck.MigrationsSafety

  # Tests run in GitHub Actions too
  setup do
    value = System.get_env("GITHUB_ACTIONS")
    System.delete_env("GITHUB_ACTIONS")

    on_exit(fn ->
      if value,
        do: System.put_env("GITHUB_ACTIONS", value),
        else: System.delete_env("GITHUB_ACTIONS")
    end)
  end

  test "it should NOT report expected code" do
    "test/example_migrations/20191026103003_create_table.exs"
    |> run_check()
    |> refute_issues()
  end

  test "it should report code that includes rejected module attribute names" do
    "test/example_migrations/20191026103002_execute_raw_sql.exs"
    |> run_check()
    |> assert_issue(fn issue ->
      assert issue.message =~
               ~r/^Raw sql executed\. .+ Fix: .+ More: https:.+#executing-sql-directly$/
    end)
  end

  test "it should print warnings for GitHub Actions" do
    path = "test/example_migrations/20191026103002_execute_raw_sql.exs"

    # Elixir may print its own warnings at the same time, when it compiles other tests
    print = fn source_code ->
      output =
        capture_io(:stderr, fn ->
          source_code |> to_source_file(path) |> run_check(MigrationsSafety) |> assert_issue()
        end)

      ~r/^::warning .*/m |> Regex.scan(output) |> Enum.join("\n")
    end

    source_code = File.read!(path)
    assert "" == print.(source_code)

    System.put_env("GITHUB_ACTIONS", "true")

    assert print.(source_code) =~
             ~r/^::warning file=.*#{path},line=3,title=Raw sql executed::SQL is/

    assert "" == print.("# credo:disable-for-this-file\n" <> source_code)

    # Credo 1.8 prints them itself, and older versions don't know this format
    argv = System.argv()
    on_exit(fn -> System.argv(argv) end)
    credo_prints? = Code.ensure_loaded?(Credo.CLI.Command.Suggest.Output.GitHub)

    for args <- [["credo", "--format", "github"], ["credo", "--strict", "--format=github"]] do
      System.argv(args)
      assert credo_prints? == (print.(source_code) == "")
    end

    System.argv(["credo", "github", "--format", "json"])
    assert print.(source_code) =~ "::warning file="
  end

  test "it should use config of the library" do
    on_exit(fn -> Application.delete_env(:excellent_migrations, :skip_checks) end)
    on_exit(fn -> Application.delete_env(:excellent_migrations, :migrations_paths) end)
    path = "test/example_migrations/20191026103002_execute_raw_sql.exs"

    Application.put_env(:excellent_migrations, :migrations_paths, ["priv/repo/migrations"])
    path |> run_check() |> refute_issues()

    Application.put_env(:excellent_migrations, :migrations_paths, ["test/example_migrations"])
    path |> run_check() |> assert_issue()

    Application.put_env(:excellent_migrations, :skip_checks, [:raw_sql_executed])
    path |> run_check() |> refute_issues()
  end

  test "it should skip old migrations only if it's configured" do
    on_exit(fn -> Application.delete_env(:excellent_migrations, :skip_older_than_days) end)
    path = "test/example_migrations/20191026103002_execute_raw_sql.exs"
    path |> run_check() |> assert_issue()

    Application.put_env(:excellent_migrations, :skip_older_than_days, 90)
    path |> run_check() |> refute_issues()

    date = Date.utc_today() |> Date.add(-1) |> Calendar.strftime("%Y%m%d")

    path
    |> File.read!()
    |> to_source_file("priv/repo/migrations/#{date}120000_a.exs")
    |> run_check(MigrationsSafety)
    |> assert_issue()
  end

  test "it should suggest once to skip old migrations" do
    on_exit(fn -> Application.delete_env(:excellent_migrations, :skip_older_than_days) end)
    source_code = File.read!("test/example_migrations/20191026103002_execute_raw_sql.exs")
    new = Date.utc_today() |> Date.add(-1) |> Calendar.strftime("%Y%m%d120000")

    suggestions = fn files, opts, command ->
      source_files =
        for {timestamp, source_code} <- files,
            do: to_source_file(source_code, "priv/repo/migrations/#{timestamp}_a.exs")

      output =
        capture_io(:stderr, fn ->
          Execution.build()
          |> Map.put(:cli_options, %{command: command, switches: Map.new(opts)})
          |> MigrationsSafety.run_on_all_source_files(source_files, [])
        end)

      # Elixir may print its own warnings at the same time, when it compiles other tests
      ~r/Dangerous migrations older than 30 days: \d+\. .*#existing-migrations\n/
      |> Regex.scan(output)
      |> Enum.map(fn [line] -> line |> String.split(". ") |> hd() end)
    end

    old = [{20_190_101_000_000, source_code}, {20_190_102_000_000, source_code <> source_code}]
    files = [{20_190_103_000_000, "create table(:recipes)"}, {new, source_code} | old]

    assert ["Dangerous migrations older than 30 days: 2"] == suggestions.(files, [], nil)
    assert [_] = suggestions.(files, [format: "oneline"], "list")
    assert [] == suggestions.([{new, source_code}], [], nil)
    assert [] == suggestions.(files, [], "diff")

    # They are read by tools
    for opts <- [
          [format: "json"],
          [format: "sarif"],
          [format: "flycheck"],
          [read_from_stdin: true]
        ],
        do: assert([] == suggestions.(files, opts, nil))

    hidden =
      for {timestamp, _} <- old, do: {timestamp, "# credo:disable-for-this-file\n" <> source_code}

    assert [] == suggestions.(hidden, [], nil)

    Application.put_env(:excellent_migrations, :skip_older_than_days, 90)
    assert [] == suggestions.(files, [], nil)
  end

  test "it should NOT check files from other folders" do
    source_code = File.read!("test/example_migrations/20191026103002_execute_raw_sql.exs")

    source_code
    |> to_source_file("lib/cookbook/recipe.ex")
    |> run_check(MigrationsSafety)
    |> refute_issues()
  end

  # The suggestion to skip old migrations is not printed in results of tests
  defp run_check(path) do
    capture_io(:stderr, fn ->
      issues = path |> File.read!() |> to_source_file(path) |> run_check(MigrationsSafety)
      send(self(), {:issues, issues})
    end)

    assert_received {:issues, issues}
    issues
  end
end
