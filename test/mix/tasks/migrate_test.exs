defmodule Mix.Tasks.Ecto.Migrate do
  # Used instead of the real task, because Ecto is not a dependency
  use Mix.Task
  def run(args), do: send(self(), {:ecto_migrate, args})
end

defmodule Mix.Tasks.ExcellentMigrations.MigrateTest do
  # The task takes folders only from application env, so tests can't be async
  use ExUnit.Case
  import ExUnit.CaptureIO
  alias Mix.Tasks.ExcellentMigrations.Migrate

  setup do
    on_exit(fn -> Application.delete_env(:excellent_migrations, :migrations_paths) end)
    Mix.Task.reenable("ecto.migrate")
    :ok
  end

  @tag :tmp_dir
  test "runs ecto.migrate if there are no dangers", %{tmp_dir: tmp_dir} do
    source_code = "defmodule Safe do\n  def change, do: create(table(:recipes))\nend"
    File.write!(Path.join(tmp_dir, "20191026103000_safe.exs"), source_code)
    Application.put_env(:excellent_migrations, :migrations_paths, [tmp_dir])

    Migrate.run(["--step", "1"])
    assert_received {:ecto_migrate, ["--step", "1"]}
  end

  @tag :tmp_dir
  test "checks folders from option --migrations-path", %{tmp_dir: tmp_dir} do
    [safe, dangerous] = for name <- ["safe", "dangerous"], do: Path.join(tmp_dir, name)
    for folder <- [safe, dangerous], do: File.mkdir_p!(folder)
    File.write!(Path.join(safe, "20191026103000_a.exs"), "create table(:recipes)")
    File.write!(Path.join(dangerous, "20191026103000_b.exs"), "drop table(:recipes)")
    Application.put_env(:excellent_migrations, :migrations_paths, [safe])

    args = ["--migrations-path", safe, "--migrations-path=#{dangerous}", "--quiet"]
    log = capture_io(fn -> assert {:shutdown, 1} == catch_exit(Migrate.run(args)) end)
    assert log =~ "[error] Table dropped"
    assert log =~ "/dangerous/20191026103000_b.exs:1\n"
    refute_received {:ecto_migrate, _}

    Application.put_env(:excellent_migrations, :migrations_paths, [dangerous])
    args = ["--migrations-path", safe, "--step", "1"]
    Migrate.run(args)
    assert_received {:ecto_migrate, ^args}
  end

  @tag :tmp_dir
  test "skips old migrations only if it's configured", %{tmp_dir: tmp_dir} do
    on_exit(fn -> Application.delete_env(:excellent_migrations, :skip_older_than_days) end)
    Application.put_env(:excellent_migrations, :migrations_paths, [tmp_dir])
    File.write!(Path.join(tmp_dir, "20191026103000_old.exs"), "drop table(:recipes)")

    for args <- [[], ["--migrations-path", tmp_dir]] do
      Application.delete_env(:excellent_migrations, :skip_older_than_days)
      log = capture_io(fn -> assert {:shutdown, 1} == catch_exit(Migrate.run(args)) end)
      assert log =~ "/20191026103000_old.exs:1\n"
      refute_received {:ecto_migrate, _}

      Application.put_env(:excellent_migrations, :skip_older_than_days, 90)
      log = capture_io(fn -> Migrate.run(args) end)
      assert log == "Skipped 1 migration older than 90 days.\n"
      assert_received {:ecto_migrate, ^args}
      Mix.Task.reenable("ecto.migrate")
    end
  end

  test "logs dangers and doesn't run ecto.migrate" do
    Application.put_env(:excellent_migrations, :migrations_paths, ["test/example_migrations"])

    log = capture_io(fn -> assert {:shutdown, 1} == catch_exit(Migrate.run([])) end)

    assert log =~ "[error] Raw sql executed"
    assert log =~ "    test/example_migrations/20191026103002_execute_raw_sql.exs:3\n"

    assert log =~
             ~r/\nDangerous migrations older than 30 days: \d+\. If they were already run, you can skip/

    refute_received {:ecto_migrate, _}
  end
end
