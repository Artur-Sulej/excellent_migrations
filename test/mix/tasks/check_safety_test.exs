defmodule Mix.Tasks.ExcellentMigrations.CheckSafetyTest do
  # Folders are taken from application env, so tests can't be async
  use ExUnit.Case
  import ExUnit.CaptureIO
  alias Mix.Tasks.ExcellentMigrations.CheckSafety

  @safe "test/example_migrations/20191026103003_create_table.exs"
  @dangerous "test/example_migrations/20191026103002_execute_raw_sql.exs"

  test "logs dangers from chosen files and exits with code 1" do
    log =
      capture_io(fn ->
        assert {:shutdown, 1} ==
                 catch_exit(CheckSafety.run(["--paths", "#{@safe},#{@dangerous}"]))
      end)

    assert log =~ "[warning] "
    assert log =~ "Raw sql executed in #{@dangerous}:3\n  https://github.com/Artur-Sulej/"
    refute log =~ @safe
  end

  test "by default checks folders from config and logs all dangers" do
    on_exit(fn -> Application.delete_env(:excellent_migrations, :migrations_paths) end)
    Application.put_env(:excellent_migrations, :migrations_paths, ["test/example_migrations"])

    log = capture_io(fn -> assert {:shutdown, 1} == catch_exit(CheckSafety.run([])) end)

    assert log =~ "Raw sql executed in #{@dangerous}:3"
    assert log =~ "Table renamed in test/example_migrations/20191026103006_rename_table.exs"
  end

  test "prints dangers also if the shell is quiet" do
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)
    Mix.shell(Mix.Shell.Quiet)

    log =
      capture_io(:stderr, fn ->
        assert {:shutdown, 1} == catch_exit(CheckSafety.run(["--paths", @dangerous]))
      end)

    assert log =~ "[warning] Raw sql executed in #{@dangerous}:3"
  end

  test "logs that there are no dangers" do
    log = capture_io(fn -> assert :ok == CheckSafety.run(["--paths", @safe]) end)
    assert log =~ "No dangerous operations detected in migrations."
  end
end
