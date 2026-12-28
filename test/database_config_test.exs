defmodule ExcellentMigrations.DatabaseConfigTest do
  use ExUnit.Case
  alias ExcellentMigrations.DatabaseConfig

  @dangers [column_added_with_default: 2, raw_sql_executed: 3]
  @dangers_when_safe [raw_sql_executed: 3]

  test "leaves all dangers when database is not configured" do
    assert @dangers == DatabaseConfig.reject_safe_operations(@dangers, nil)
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
          [engine: :postgres],
          [version: "16"],
          :postgres
        ] do
      assert_raise ArgumentError, ~r/invalid :database in :excellent_migrations config/, fn ->
        DatabaseConfig.reject_safe_operations([], database)
      end
    end
  end

  defp reject_safe_operations(engine, version) do
    DatabaseConfig.reject_safe_operations(@dangers, engine: engine, version: version)
  end
end
