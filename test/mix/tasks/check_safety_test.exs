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

  describe "with migrations of different age" do
    setup %{tmp_dir: tmp_dir} do
      on_exit(fn ->
        for option <- [:migrations_paths, :start_after, :skip_older_than_days],
            do: Application.delete_env(:excellent_migrations, option)
      end)

      Application.put_env(:excellent_migrations, :migrations_paths, [tmp_dir])
    end

    @describetag :tmp_dir

    test "uses both options from config and tells about old ones", %{tmp_dir: tmp_dir} do
      paths =
        for days <- [100, 40, 1], do: create_migration(tmp_dir, days, "drop table(:recipes)")

      [oldest, older, new] = paths

      found = fn config ->
        for option <- [:start_after, :skip_older_than_days],
            do: Application.put_env(:excellent_migrations, option, config[option])

        log = check([])
        info = Regex.run(~r/Skipped .* days\.|Dangerous migrations older .*?\./, log)
        {Enum.filter(paths, &(log =~ Path.basename(&1))), info}
      end

      assert {paths, ["Dangerous migrations older than 30 days: 2."]} == found.([])

      assert {[older, new], ["Skipped 1 migration older than 90 days."]} ==
               found.(skip_older_than_days: 90)

      assert {[new], nil} == found.(start_after: timestamp(40))

      assert {[older, new], ["Skipped 1 migration older than 30 days."]} ==
               found.(start_after: timestamp(100), skip_older_than_days: 30)

      assert {[older, new], ["Skipped 1 migration older than 60 days."]} ==
               found.(start_after: timestamp(40), skip_older_than_days: 60)
    end

    test "tells about skipped ones also if there are no dangers", %{tmp_dir: tmp_dir} do
      create_migration(tmp_dir, 100, "drop table(:recipes)")
      Application.put_env(:excellent_migrations, :skip_older_than_days, 90)

      assert capture_io(fn -> assert :ok == CheckSafety.run([]) end) ==
               "No dangerous operations detected in migrations.\n" <>
                 "Skipped 1 migration older than 90 days.\n"
    end

    test "always checks files from option --paths", %{tmp_dir: tmp_dir} do
      path = create_migration(tmp_dir, 100, "drop table(:recipes)")

      for days <- [nil, 90] do
        Application.put_env(:excellent_migrations, :skip_older_than_days, days)
        log = check(["--paths", path])
        assert log =~ path
        refute log =~ ~r/older than/
      end
    end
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

  defp check(args),
    do: capture_io(fn -> assert {:shutdown, 1} == catch_exit(CheckSafety.run(args)) end)

  defp create_migration(folder, days, source_code) do
    path = Path.join(folder, "#{timestamp(days)}_a.exs")
    File.write!(path, source_code)
    path
  end

  defp timestamp(days_ago),
    do: Date.utc_today() |> Date.add(-days_ago) |> Calendar.strftime("%Y%m%d120000")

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
