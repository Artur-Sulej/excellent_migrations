Application.ensure_all_started(:credo)

defmodule ExcellentMigrations.CredoCheck.MigrationsSafetyTest do
  use Credo.Test.Case
  import ExUnit.CaptureIO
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

  test "it should NOT check files from other folders" do
    source_code = File.read!("test/example_migrations/20191026103002_execute_raw_sql.exs")

    source_code
    |> to_source_file("lib/cookbook/recipe.ex")
    |> run_check(MigrationsSafety)
    |> refute_issues()
  end

  defp run_check(path) do
    path
    |> File.read!()
    |> to_source_file(path)
    |> run_check(MigrationsSafety)
  end
end
