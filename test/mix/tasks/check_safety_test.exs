defmodule Mix.Tasks.ExcellentMigrations.CheckSafetyTest do
  # Folders are taken from application env, so tests can't be async
  use ExUnit.Case
  import ExUnit.CaptureIO
  alias Mix.Tasks.ExcellentMigrations.CheckSafety

  @safe "test/example_migrations/20191026103003_create_table.exs"
  @dangerous "test/example_migrations/20191026103002_execute_raw_sql.exs"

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

  test "logs dangers from chosen files and exits with code 1" do
    log =
      capture_io(fn ->
        assert {:shutdown, 1} ==
                 catch_exit(CheckSafety.run(["--paths", "#{@safe},#{@dangerous}"]))
      end)

    assert log =~ "[warning] Raw sql executed\n  Why: "
    assert log =~ "\n  Found in:\n    #{@dangerous}:3\n"
    refute log =~ @safe
  end

  test "by default checks folders from config and logs all dangers" do
    on_exit(fn -> Application.delete_env(:excellent_migrations, :migrations_paths) end)
    Application.put_env(:excellent_migrations, :migrations_paths, ["test/example_migrations"])

    log = capture_io(fn -> assert {:shutdown, 1} == catch_exit(CheckSafety.run([])) end)

    assert log =~ "Raw sql executed"
    assert log =~ "    #{@dangerous}:3\n"
    assert log =~ "Table renamed"
    assert log =~ "    test/example_migrations/20191026103006_rename_table.exs:"
  end

  test "prints warnings for GitHub Actions automatically" do
    check = fn -> capture_both(fn -> CheckSafety.run(["--paths", @dangerous]) end) end

    assert {report, ""} = check.()
    System.put_env("GITHUB_ACTIONS", "true")

    # The report stays the same, because it may be saved to a file
    assert {^report, warnings} = check.()
    assert warnings =~ ~r/^::warning file=.*#{@dangerous},line=3,title=Raw sql executed::.*\n$/
  end

  test "prints warnings for GitHub Actions if they are turned on" do
    check = &capture_both(fn -> CheckSafety.run(["--paths", &1, "--format", "github"]) end)

    assert {_report, "::warning file=" <> _} = check.(@dangerous)
    assert {_report, ""} = check.(@safe)
  end

  test "raises if the format is unknown" do
    assert_raise Mix.Error, ~r/Unknown format: gitlab/, fn ->
      CheckSafety.run(["--paths", @safe, "--format", "gitlab"])
    end
  end

  test "suggests start_after only if it has an effect and is not set" do
    on_exit(fn ->
      Application.delete_env(:excellent_migrations, :migrations_paths)
      Application.delete_env(:excellent_migrations, :start_after)
    end)

    check = fn args ->
      capture_io(fn -> assert {:shutdown, 1} == catch_exit(CheckSafety.run(args)) end)
    end

    Application.put_env(:excellent_migrations, :migrations_paths, ["test/example_migrations"])
    assert check.([]) =~ "To skip old migrations, set `start_after`"

    all = "test/example_migrations/*.exs" |> Path.wildcard() |> Enum.join(",")
    refute check.(["--paths", all]) =~ "start_after"

    Application.put_env(:excellent_migrations, :start_after, "2018")
    refute check.([]) =~ "start_after"
  end

  test "prints dangers also if the shell is quiet" do
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)
    Mix.shell(Mix.Shell.Quiet)

    log =
      capture_io(:stderr, fn ->
        assert {:shutdown, 1} == catch_exit(CheckSafety.run(["--paths", @dangerous]))
      end)

    assert log =~ "[warning] Raw sql executed"
    assert log =~ "    #{@dangerous}:3\n"
  end

  test "logs that there are no dangers" do
    log = capture_io(fn -> assert :ok == CheckSafety.run(["--paths", @safe]) end)
    assert log =~ "No dangerous operations detected in migrations."
  end

  # Returns the report from standard output and warnings from standard error
  defp capture_both(fun) do
    run = fn ->
      try do
        fun.()
      catch
        :exit, {:shutdown, 1} -> :dangerous
      end
    end

    warnings =
      capture_io(:stderr, fn -> send(self(), {:report, capture_io(fn -> run.() end)}) end)

    assert_received {:report, report}
    {report, ~r/^::warning .*\n/m |> Regex.scan(warnings) |> Enum.join()}
  end
end
