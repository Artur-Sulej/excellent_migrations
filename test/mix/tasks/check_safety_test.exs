defmodule Mix.Tasks.ExcellentMigrations.CheckSafetyTest do
  use ExUnit.Case, async: true
  import ExUnit.CaptureLog
  alias Mix.Tasks.ExcellentMigrations.CheckSafety

  @safe "test/example_migrations/20191026103003_create_table.exs"
  @dangerous "test/example_migrations/20191026103002_execute_raw_sql.exs"

  test "logs dangers from chosen files and exits with code 1" do
    log =
      capture_log(fn ->
        assert {:shutdown, 1} ==
                 catch_exit(CheckSafety.run(["--paths", "#{@safe},#{@dangerous}"]))
      end)

    assert log =~ "[warn"
    assert log =~ "Raw sql executed in #{@dangerous}:3\n  https://github.com/Artur-Sulej/"
    refute log =~ @safe
  end

  test "checks the whole project by default" do
    # There are no folders named `migrations` with dangers in this project
    log = capture_log(fn -> assert :ok == CheckSafety.run([]) end)
    assert log =~ "No dangerous operations detected in migrations."
  end

  test "logs that there are no dangers" do
    log = capture_log(fn -> assert :ok == CheckSafety.run(["--paths", @safe]) end)
    assert log =~ "No dangerous operations detected in migrations."
  end
end
