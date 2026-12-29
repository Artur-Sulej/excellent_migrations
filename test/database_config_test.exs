defmodule ExcellentMigrations.DatabaseConfigTest do
  use ExUnit.Case
  alias ExcellentMigrations.DatabaseConfig

  @dangers [column_added_with_default: 2, raw_sql_executed: 3]
  @dangers_when_safe [raw_sql_executed: 3]

  @postgres_specific [
    index_not_concurrently: 1,
    index_concurrently_without_disable_ddl_transaction: 2,
    index_concurrently_without_disable_migration_lock: 2,
    json_column_added: 3
  ]

  @expression_default [column_added_with_expression_default: 4]
  @unknown_default [column_added_with_unknown_default: 5]

  test "treats a constant default as safe unless an old version is configured" do
    for config <- [nil, [], [engine: :postgres], [engine: :mysql], [engine: :mariadb]] do
      assert @dangers_when_safe == DatabaseConfig.reject_safe_operations(@dangers, config)
    end

    assert @dangers == reject_safe_operations(:postgres, 10)
  end

  test "detects engine from the installed driver" do
    all = @postgres_specific ++ @expression_default ++ @unknown_default
    expected = &(&1 ++ [column_added_with_default: 4, column_added_with_default: 5])

    # Unknown engine: reports everything that is dangerous in any of them
    assert expected.(@postgres_specific) == reject_with_drivers(all, nil, [])
    assert expected.(@postgres_specific) == reject_with_drivers(all, nil, [Postgrex, MyXQL])

    assert @postgres_specific ++ [column_added_with_default: 5] ==
             reject_with_drivers(all, nil, [Postgrex])

    assert expected.([]) == reject_with_drivers(all, nil, [MyXQL])
  end

  test "uses engine from config instead of the installed driver" do
    for drivers <- [[], [Postgrex], [MyXQL], [Postgrex, MyXQL]] do
      dangers = @postgres_specific ++ @expression_default
      assert [] == reject_with_drivers(dangers, [engine: :mariadb], drivers)
      assert @postgres_specific == reject_with_drivers(dangers, [engine: :postgres], drivers)
    end
  end

  test "explains that a driver is missing if only a version is configured" do
    for drivers <- [[], [Postgrex, MyXQL]] do
      assert_raise ArgumentError, ~r/exactly one of `postgrex` and\n`myxql`/, fn ->
        reject_with_drivers(@dangers, [version: "10"], drivers)
      end
    end
  end

  test "uses the installed driver if only a version is configured" do
    assert @dangers == reject_with_drivers(@dangers, [version: "10"], [Postgrex])
    assert @dangers_when_safe == reject_with_drivers(@dangers, [version: "16"], [Postgrex])
    assert @dangers == reject_with_drivers(@dangers, [version: "5.7"], [MyXQL])
  end

  test "accepts versions as reported by databases" do
    for {engine, version} <- [
          postgres: 16,
          postgres: "16.4 (Debian 16.4-1.pgdg120+1)",
          postgres: "17beta1",
          postgres: "PostgreSQL 16.4 (Debian 16.4-1.pgdg120+1) on aarch64-unknown-linux-gnu",
          mysql: "8.0.36-28",
          mariadb: "10.11.6-MariaDB"
        ] do
      assert @dangers_when_safe == reject_safe_operations(engine, version)
    end

    for {engine, version} <- [
          postgres: 10,
          postgres: "9.6.24",
          mysql: "5.7.44-log",
          mariadb: "10.3.1-MariaDB"
        ] do
      assert @dangers == reject_safe_operations(engine, version)
    end
  end

  test "raises on invalid config even if there are no dangers" do
    for database <- [
          [engine: :postgresql, version: "16"],
          [engine: :postgres, version: "latest"],
          [engine: :postgres, version: "100023"],
          [engine: :postgres, version: 100_023],
          [engine: :postgres, version: 10.3],
          [engine: :postgres, versoin: "16"],
          [version: "16"],
          :postgres
        ] do
      assert_raise ArgumentError, ~r/invalid :database in :excellent_migrations config/, fn ->
        DatabaseConfig.reject_safe_operations([], database)
      end
    end
  end

  defp reject_with_drivers(dangers, config, drivers) do
    DatabaseConfig.reject_safe_operations(dangers, config, &(&1 in drivers))
  end

  defp reject_safe_operations(engine, version) do
    DatabaseConfig.reject_safe_operations(@dangers, engine: engine, version: version)
  end
end
