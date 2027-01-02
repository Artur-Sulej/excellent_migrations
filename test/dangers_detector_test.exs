defmodule ExcellentMigrations.DangersDetectorTest do
  use ExUnit.Case
  alias ExcellentMigrations.DangersDetector
  doctest DangersDetector

  # A constant default is not safe there
  @old_database [database: [engine: :postgres, version: "10"]]

  test "detects dangers in AST" do
    {ast, source_code} = get_ast_and_source("20191026103002_execute_raw_sql.exs")

    assert [raw_sql_executed: 3] == DangersDetector.detect_dangers(ast, source_code)
  end

  test "a comment with an unknown type doesn't break the comment above it" do
    source_code = """
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    # excellent_migrations:safety-assured-for-next-line raw_sql_executd
    execute("DROP TABLE dumplings")
    """

    ExUnit.CaptureIO.capture_io(:stderr, fn -> assert [] == detect_dangers(source_code) end)
  end

  test "a comment works above a result matched in a separate line" do
    source_code = """
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    %{rows: rows} =
      repo().query!("SELECT backfill()")
    """

    assert [] == detect_dangers(source_code)

    assert [raw_sql_executed: 2] == detect_dangers("result =\n  repo().query!(sql)")
  end

  test "skips dangers with safety assured config comments" do
    {ast, source_code} =
      get_ast_and_source("20191026103009_safety_assured_with_config_comments.exs")

    assert [] == DangersDetector.detect_dangers(ast, source_code)
  end

  test "checks function down only if it is configured" do
    source_code = """
    def up do
      drop table(:dumplings)
    end

    def down, do: execute("CREATE TABLE dumplings ()")

    def down(helper), do: execute(helper)
    """

    ast = Code.string_to_quoted!(source_code)

    assert [table_dropped: 2, raw_sql_executed: 7] ==
             DangersDetector.detect_dangers(ast, source_code)

    assert [table_dropped: 2, raw_sql_executed: 5, raw_sql_executed: 7] ==
             DangersDetector.detect_dangers(ast, source_code, check_down: true)
  end

  test "checks SQL for a rollback only if it is configured" do
    source_code = """
    execute("ALTER TABLE dumplings VALIDATE CONSTRAINT positive_size", "DROP TABLE dumplings")
    execute("COMMENT ON TABLE dumplings IS 'tasty'", fn -> repo().delete_all("dumplings") end)
    execute("DROP TABLE dumplings", "")
    """

    assert [raw_sql_executed: 3] == detect_dangers(source_code)

    captured = """
    def change, do: execute(&execute_up/0, &execute_down/0)
    defp execute_up, do: repo().query!("UPDATE dumplings SET size = 1")
    defp execute_down, do: repo().query!("UPDATE dumplings SET size = 2")
    """

    assert [raw_sql_executed: 1] == detect_dangers(captured)

    assert [
             raw_sql_executed: 1,
             operation_delete: 2,
             raw_sql_executed: 2,
             raw_sql_executed: 3
           ] == detect_dangers(source_code, check_down: true)
  end

  test "a rollback doesn't run together with a migration" do
    source_code = """
    def up, do: alter(table(:dumplings), do: add(:size, :integer))
    def down, do: repo().all(query)
    """

    assert [] == detect_dangers(source_code)
  end

  test "checks function down if it's called from other code" do
    assert [raw_sql_executed: 2] ==
             detect_dangers("""
             defmodule Helper do
               def down, do: execute("DROP TABLE dumplings")
             end

             def up, do: Helper.down()
             def down, do: :ok
             """)

    assert [table_dropped: 2] ==
             detect_dangers("def up, do: down()\ndef down, do: drop(table(:dumplings))")

    assert [] ==
             detect_dangers("""
             def up, do: Oban.Migration.up(version: 12)
             def down, do: Oban.Migration.down(version: 1)
             """)
  end

  test "checks up and down separately" do
    source_code = """
    def up do
      create index(:dumplings, [:dough])
    end

    def down do
      create table(:dumplings)
      create index(:dumplings, [:size])
      create index(:recipes, [:name])
    end
    """

    assert [index_not_concurrently: 2] == detect_dangers(source_code)

    assert [index_not_concurrently: 2, index_not_concurrently: 8] ==
             detect_dangers(source_code, check_down: true)
  end

  # It was used instead of config comments before version 0.3.0
  test "ignores module attribute @safety_assured" do
    for value <- [":all", ":raw_sql_executed", "[:raw_sql_executed]", "@dangers"] do
      source_code = "@safety_assured #{value}\nexecute(\"DROP TABLE dumplings\")"
      assert [raw_sql_executed: 2] == detect_dangers(source_code), value
    end
  end

  test "detects dangers when options are not a literal list" do
    source_code = """
    @opts opts()
    create index(:dumplings, [:dough], @opts)
    drop index(:dumplings, [:dough], [concurrently: true] ++ opts())
    """

    ast = Code.string_to_quoted!(source_code)

    assert [
             index_not_concurrently: 2,
             index_concurrently_without_disable_migration_lock: 3,
             index_concurrently_without_disable_ddl_transaction: 3,
             index_concurrently_with_other_changes: 3
           ] == DangersDetector.detect_dangers(ast, source_code)
  end

  test "reads literal options concatenated with other ones" do
    source_code = """
    alter table(:recipes) do
      add :a, :text, [default: "x", null: false] ++ opts
      add :b, :text, @opts ++ [default: "x"]
      add :c, :text, opts1 ++ opts2
    end
    """

    assert [column_added_with_default: 2, column_added_with_default: 3] ==
             detect_dangers(source_code, @old_database)
  end

  test "detects dangers in any kind of code" do
    dangers = [
      raw_sql_executed: ~s|execute("DROP TABLE recipes")|,
      operation_insert: "Cookbook.Repo.insert!(recipe)",
      table_dropped: "drop(table(:recipes))",
      index_not_concurrently: "create(index(:recipes, [:name]))",
      column_added_with_default: "alter(table(:recipes), do: add(:size, :integer, default: 1))"
    ]

    codes = [
      "CODE",
      "result = CODE",
      "[1] ++ [CODE]",
      "[1] ++ Enum.map(list, fn _ -> CODE end)",
      "Enum.map(list, fn _ -> CODE end) ++ [1]",
      "[1 | [CODE]]",
      "%{key: CODE}",
      "{1, CODE}",
      "if condition, do: CODE, else: :ok",
      "case x do\n  1 -> CODE\n  _ -> :ok\nend",
      "for x <- list, do: CODE",
      "with {:ok, _} <- CODE, do: :ok",
      "try do\n  CODE\nrescue\n  _ -> :ok\nend",
      "x |> then(fn _ -> CODE end)",
      "CODE |> IO.inspect()",
      "helper(CODE)",
      ~s|"text \#{CODE}"|
    ]

    for {type, danger} <- dangers,
        code <- codes,
        function <- ["def up", "def change", "defp helper"] do
      source_code = "#{function} do\n#{String.replace(code, "CODE", danger)}\nend"
      assert [type] == source_code |> detect_dangers(@old_database) |> Keyword.keys(), source_code
    end
  end

  test "treats an index as concurrent if the option can't be read" do
    for concurrently <- ["Mix.env() != :test", "@concurrently"] do
      assert [
               index_concurrently_without_disable_migration_lock: 2,
               index_concurrently_without_disable_ddl_transaction: 2
             ] ==
               detect_dangers("""
               # excellent_migrations:safety-assured-for-next-line index_not_concurrently
               create index(:dumplings, [:dough], concurrently: #{concurrently})
               """)
    end

    assert [index_not_concurrently: 1] ==
             detect_dangers("create index(:dumplings, [:dough], concurrently: false)")
  end

  test "detects all concurrent operations without disabling lock and transaction" do
    for function <- ~w(create create_if_not_exists drop drop_if_exists),
        index <- ~w(index unique_index) do
      assert [
               index_concurrently_without_disable_migration_lock: 1,
               index_concurrently_without_disable_ddl_transaction: 1
             ] == detect_dangers("#{function} #{index}(:dumplings, [:dough], concurrently: true)")
    end
  end

  test "detects a concurrent index with changes that can't be run again" do
    index =
      "@disable_ddl_transaction true\n@disable_migration_lock true\ncreate index(:a, [:b], concurrently: true)"

    detect =
      &(detect_dangers("#{index}\n#{&1}")
        |> Keyword.get_values(:index_concurrently_with_other_changes))

    for change <- [
          "alter table(:a), do: add(:c, :text)",
          "alter table(:a) do\n  modify(:d, :text, from: :text)\n  remove(:c)\nend",
          "alter table(:a), do: timestamps(null: true)",
          "create table(:c) do\n  add :d, :text\nend",
          "drop table(:c)",
          "create index(:c, [:d])",
          "drop index(:c, [:d], concurrently: false)",
          "create constraint(:a, :c, check: \"b > 0\", validate: false)",
          "drop constraint(:a, :c)",
          "rename table(:a), :c, to: :d",
          "if x do\n  rename index(:a, [:c]), to: \"d\"\nend"
        ] do
      assert [3] == detect.(change), change
    end

    for change <- [
          "",
          "create index(:c, [:d], concurrently: true)",
          "drop index(:c, [:d], concurrently: true)",
          "index = index(:c, [:d], concurrently: true)\ncreate index",
          "alter table(:a) do\n  add_if_not_exists :c, :text\n  modify :d, :text, from: :text\nend",
          "alter table(:a), do: remove_if_exists(:c, :text)",
          "create_if_not_exists table(:c) do\n  add :d, :text\n  timestamps()\nend",
          "create_if_not_exists index(:c, [:d])",
          "drop_if_exists constraint(:a, :c)",
          "execute \"SET lock_timeout TO '5s'\"",
          "execute \"DROP INDEX CONCURRENTLY IF EXISTS d\"",
          "def down do\n  drop table(:c)\nend",
          "add(:c, :d)"
        ] do
      assert [] == detect.(change), change
    end

    assert [] == detect_dangers("create table(:a)\ncreate index(:a, [:b])")
  end

  test "ignores option concurrently of other functions" do
    assert [] == detect_dangers("create view(:dumplings, [:dough], concurrently: true)")
  end

  describe "indexes that are not created directly" do
    test "are detected in the line where they are defined" do
      for create <- [
            "index = index(:dumplings, [:dough])\ncreate index",
            "index = :dumplings |> index([:dough])\ncreate(index)",
            "indexes = [index(:dumplings, [:dough])]\nEnum.each(indexes, &create/1)",
            "indexes = [unique_index(:dumplings, [:dough])]\nEnum.each(indexes, &create(&1))",
            "indexes = [index(:dumplings, [:dough])]\nfor index <- indexes, do: create(index)",
            "@index index(:dumplings, [:dough])\ndef change, do: create_if_not_exists(@index)",
            "defp dough, do: index(:dumplings, [:dough])\ndef change, do: create(dough())",
            "defp dough(name), do: index(:dumplings, name, [])\ndef change, do: create(dough(name))",
            "index = Ecto.Migration.index(:dumplings, [:dough])\nEcto.Migration.create(index)",
            "defp index, do: index(:dumplings, [:dough])\ndef change, do: create(index())",
            "index = index(:dumplings, [:dough])\ndrop index",
            "index = index(:dumplings, [:dough])\ndrop index, mode: :cascade"
          ] do
        assert [index_not_concurrently: 1] == detect_dangers(create), create
      end
    end

    test "are detected once, no matter how many times they are created" do
      source_code = """
      def up do
        drop dough()
        create dough()
        Enum.each(others(), &create/1)
      end

      def down, do: drop(dough())

      defp dough, do: index(:dumplings, [:dough], concurrently: true)

      defp others do
        [
          index(:dumplings, [:size]),
          index(:dumplings, [:a, :b, :c, :d])
        ]
      end
      """

      assert [
               index_not_concurrently: 13,
               index_not_concurrently: 14,
               many_columns_index: 14,
               index_concurrently_without_disable_migration_lock: 9,
               index_concurrently_without_disable_ddl_transaction: 9,
               index_concurrently_with_other_changes: 9
             ] == detect_dangers(source_code)
    end

    test "are safe in the same cases as other indexes" do
      for source_code <- [
            """
            @disable_ddl_transaction true
            @disable_migration_lock true
            index = index(:dumplings, [:dough], concurrently: true)
            create index
            """,
            """
            def change do
              create table(:dumplings)
              indexes = [index(:dumplings, [:dough])]
              Enum.each(indexes, &create/1)
            end
            """,
            """
            # excellent_migrations:safety-assured-for-next-line index_not_concurrently
            index = index(:dumplings, [:dough])
            create index
            """,
            """
            def up, do: :ok

            def down do
              index = index(:dumplings, [:dough])
              create index
            end
            """
          ] do
        assert [] == detect_dangers(source_code), source_code
      end
    end

    test "are detected also if it's not known what happens to them" do
      for source_code <- [
            "index = index(:dumplings, [:dough])",
            "MyApp.Migration.create_safely(index(:dumplings, [:dough]))",
            "defp dough, do: index(:dumplings, [:dough])\ndef down, do: create(dough())",
            "defp dough, do: index(:dumplings, [:dough])\ndef up do\n  create table(:dumplings)\n  create dough()\nend"
          ] do
        assert [index_not_concurrently: 1] == detect_dangers(source_code), source_code
      end
    end

    test "are not confused with other code" do
      for source_code <- [
            "rename index(:dumplings, [:dough]), to: \"dough\"",
            "def index(conn, params), do: conn",
            "defp index(table, columns), do: table",
            "index = 1\nindex + 1",
            "create index"
          ] do
        assert [] == detect_dangers(source_code), source_code
      end
    end
  end

  test "reports the line of the concurrent index" do
    source_code = """
    create index(:dumplings, [:dough], concurrently: true)
    create index(:dumplings, [:size], name: :dumplings_size)
    """

    assert 1 ==
             source_code
             |> detect_dangers()
             |> Keyword.get(:index_concurrently_without_disable_migration_lock)
  end

  test "detects dangers in functions called with a module name" do
    assert [
             raw_sql_executed: 1,
             raw_sql_executed: 2,
             index_not_concurrently: 3,
             index_not_concurrently: 4,
             column_volatile_default: 5
           ] ==
             """
             Ecto.Migration.execute("DROP TABLE recipes")
             "DROP TABLE recipes" |> Ecto.Migration.execute()
             Ecto.Migration.create(Ecto.Migration.index(:recipes, [:name]))
             :recipes |> Ecto.Migration.index([:name]) |> Ecto.Migration.create()
             Ecto.Migration.alter table(:recipes), do: Ecto.Migration.add(:number, :serial)
             """
             |> detect_dangers()
  end

  test "reads literal options merged with other ones" do
    for options <- [
          ~s([{:default, 1} | opts]),
          "Keyword.merge([default: 1], opts)",
          "Keyword.merge(@opts, null: false, default: 1)",
          "Keyword.put(opts, :default, 1)",
          "Keyword.put_new([null: false], :default, 1)",
          "[null: false] ++ [{:default, 1} | opts]"
        ] do
      source_code = "alter table(:recipes) do\n  add :size, :integer, #{options}\nend"
      assert [column_added_with_default: 2] == detect_dangers(source_code, @old_database), options
    end

    assert [] ==
             detect_dangers(
               "create constraint(:r, :c, Keyword.merge([validate: true], validate: false))"
             )
  end

  test "treats all values other than fragments as safe defaults in a newer database" do
    config = [database: [engine: :postgres, version: 16]]

    for default <- [
          "~D[2026-01-01]",
          "~U[2026-01-01 00:00:00Z]",
          ~S|~s({"a": 1})|,
          "~w(a b)",
          "60 * 60 * 24",
          "-1.5",
          ~s|"a" <> "b"|,
          ~s|Decimal.new("0")|,
          "DateTime.utc_now()",
          ~S|[%{"a" => 1}, %{"b" => nil}]|,
          "[Decimal.new(0), Decimal.new(1)]"
        ] do
      source_code = "alter table(:recipes) do\n  add :value, :text, default: #{default}\nend"
      assert [] == detect_dangers(source_code, config), default
    end

    for default <- [
          "@default",
          "default()",
          "Helper.default()",
          ~S|Helper.default("#{name}", [])|,
          "60 * @minutes",
          ~S|[%{"a" => value}]|,
          "value"
        ] do
      source_code = "alter table(:recipes) do\n  add :value, :text, default: #{default}\nend"
      assert [column_added_with_default: 2] == detect_dangers(source_code, config), default
    end
  end

  test "detects only indexes on expressions in MySQL" do
    source_code = """
    create index(:recipes, [:name])
    create unique_index(:recipes, ["name(10)", "size DESC"])
    create index(:recipes, ["(lower(name))"])
    create unique_index(:recipes, [:size, desc: "(lower(name))"])
    drop index(:recipes, :size)
    create index(:recipes, [:size], concurrently: true)
    """

    detect = &(source_code |> detect_dangers(database: [engine: &1]) |> Keyword.values())
    assert [3, 4] == detect.(:mysql)
    assert [] == detect.(:mariadb)
    assert [1, 2, 3, 4, 5, 6, 6, 6] == detect.(:postgres)

    assert [index_not_concurrently: 3, index_not_concurrently: 4] ==
             detect_dangers(source_code, database: [engine: :mysql])
  end

  test "detects indexes in MySQL that may be on expressions" do
    config = [database: [engine: :mysql]]

    for columns <- [
          ~S|[:size] ++ ["(lower(name))"]|,
          ~S|[:size, "(#{sql})"]|,
          ~S|["(" <> sql]|,
          "[~s|(lower(name))|]",
          "[~S|(lower(name))|]",
          "~W[(id+1)]",
          "~w[(id+1)]",
          "~w[name (id+1)]",
          ~S|~w[#{columns}]|,
          "@columns",
          "[column]",
          "[:size | columns]",
          ~S|["#{column}"]|
        ] do
      source_code = "create index(:recipes, #{columns})"
      assert [index_not_concurrently: 1] == detect_dangers(source_code, config), columns
    end

    for columns <- [
          "[:size] ++ [:name]",
          "~w(name size)a",
          "~w(name size)",
          "~W(name size)a",
          "[~s(name), ~S(size)]",
          ~S|["name #{direction}"]|,
          "[desc: :name]",
          ":name",
          ~s|"name"|
        ] do
      assert [] == detect_dangers("create index(:recipes, #{columns})", config), columns
    end
  end

  test "treats expressions in parentheses as unsafe defaults in MySQL" do
    detect = fn default, engine, version ->
      detect_dangers(
        "alter table(:recipes) do\n  add :value, :map, default: #{default}\nend",
        database: [engine: engine, version: version]
      )
    end

    for default <- [
          "%{}",
          ~S|%{"a" => 1}|,
          "~D[2026-01-01]",
          "~T[10:00:00]",
          "~N[2026-01-01 10:00:00]",
          "~U[2026-01-01 10:00:00Z]",
          "DateTime.utc_now()",
          ~s|Decimal.new("0")|,
          ~s|fragment("('[]')")|,
          ~s|fragment(" (NOW())")|
        ] do
      assert [column_added_with_default: 2] == detect.(default, :mysql, "8.4"), default
      assert [] == detect.(default, :mariadb, "10.11"), default
      assert [] == detect.(default, :postgres, "18"), default
      assert [column_added_with_default: 2] == detect.(default, :mariadb, "10.2"), default
    end

    for default <- ["1", "nil", ~s|"a"|, ~s|fragment("NOW()")|, ~s|fragment("CURRENT_TIMESTAMP")|] do
      assert [] == detect.(default, :mysql, "8.4"), default
    end
  end

  test "treats defaults that can't be read as unsafe for every database version" do
    source_code = """
    @random_uuid fragment("gen_random_uuid()")

    alter table(:recipes) do
      add :a, :uuid, default: @random_uuid
      add :b, :uuid, default: random_uuid()
      add :c, :uuid, default: Ecto.Migration.fragment("gen_random_uuid()")
      add :d, :uuid, default: fragment("gen_random_uuid()")
      add :e, :integer, default: -1
      add :f, :map, default: %{"a" => [1, nil, true]}
      add :g, :text, default: "\#{@prefix}-1"
      add :h, {:array, :text}, default: []
      add :i, :utc_datetime, default: fragment("now()")
    end
    """

    assert [
             column_added_with_default: 5,
             column_volatile_default: 4,
             column_volatile_default: 6,
             column_volatile_default: 7
           ] == detect_dangers(source_code, database: [engine: :postgres, version: "16"])

    assert [4, 5, 6, 7, 8, 9, 10, 11, 12] ==
             source_code
             |> detect_dangers(@old_database)
             |> Keyword.get_values(:column_added_with_default)
  end

  test "skips adding a column with a default when safe for the database version" do
    {ast, source_code} = get_ast_and_source("20191026103007_add_column_with_default_value.exs")

    databases = [
      [engine: :postgres, version: "11.0.0"],
      [engine: :mysql, version: "8.0.12"],
      [engine: :mariadb, version: "10.3.2"]
    ]

    for database <- databases do
      assert [] == DangersDetector.detect_dangers(ast, source_code, database: database)
    end
  end

  test "supports database versions with only major or major and minor components" do
    {ast, source_code} = get_ast_and_source("20191026103007_add_column_with_default_value.exs")

    databases = [
      [engine: :postgres, version: "11"],
      [engine: :mysql, version: "8"],
      [engine: :mariadb, version: "10.3"]
    ]

    for database <- databases do
      assert [] == DangersDetector.detect_dangers(ast, source_code, database: database)
    end
  end

  test "detects adding a column with a default on older database versions" do
    {ast, source_code} = get_ast_and_source("20191026103007_add_column_with_default_value.exs")

    databases = [
      [engine: :postgres, version: "10"],
      [engine: :mysql, version: "7.9"],
      [engine: :mariadb, version: "10.2"],
      [engine: :mysql, version: "8.0.11"],
      [engine: :mariadb, version: "10.3.1"]
    ]

    for database <- databases do
      assert [column_added_with_default: 4, column_added_with_default: 5] ==
               DangersDetector.detect_dangers(ast, source_code, database: database)
    end
  end

  test "still detects a volatile default on a supported database version" do
    source_code = """
    alter table("recipes") do
      add(:identifier, :uuid, default: fragment("uuid_generate_v4()"))
    end
    """

    ast = Code.string_to_quoted!(source_code)

    assert [column_volatile_default: 2] ==
             DangersDetector.detect_dangers(ast, source_code,
               database: [engine: :postgres, version: "11.0.0"]
             )
  end

  defp get_ast_and_source(path) do
    source_code = File.read!("test/example_migrations/#{path}")
    ast = Code.string_to_quoted!(source_code)
    {ast, source_code}
  end

  test "detects dangers in pipelines" do
    source_code = """
    :dumplings |> index([:dough]) |> create()
    :dumplings |> index([:dough]) |> create_if_not_exists()
    index(:dumplings, [:dough]) |> drop()
    :dumplings |> index([:dough], concurrently: true) |> create()
    :dumplings |> table() |> drop()
    """

    assert [
             index_not_concurrently: 1,
             index_not_concurrently: 2,
             index_not_concurrently: 3,
             table_dropped: 5,
             index_concurrently_without_disable_migration_lock: 4,
             index_concurrently_without_disable_ddl_transaction: 4,
             index_concurrently_with_other_changes: 4
           ] == DangersDetector.detect_dangers(Code.string_to_quoted!(source_code), source_code)
  end

  test "detects index dropped concurrently with a mode, without disabling lock and transaction" do
    assert [
             index_concurrently_without_disable_migration_lock: 1,
             index_concurrently_without_disable_ddl_transaction: 1
           ] ==
             detect_dangers(
               "drop index(:dumplings, [:dough], concurrently: true), mode: :cascade"
             )
  end

  test "does not crash on pipelines with a target that is not a call" do
    source_code = """
    :dumplings |> 1
    :dumplings |> &index/1
    :dumplings |> table() |> drop
    """

    assert [table_dropped: 3] ==
             DangersDetector.detect_dangers(Code.string_to_quoted!(source_code), source_code)
  end

  describe "small tables" do
    @on_size """
    create index(:dumplings, [:dough])
    create constraint(:dumplings, :positive_size, check: "size > 0")
    alter table(:dumplings) do
      add :a, :integer, default: 1
      add :b, :uuid, default: fragment("gen_random_uuid()")
      add :c, :integer, default: @default
      add :d, :bigserial
      add :e, references(:fillings)
      add :f, :integer, generated: "ALWAYS AS (size * 2) STORED"
    end
    drop index(:dumplings, [:size]), mode: :cascade
    create index(:dumplings, ["(lower(name))"])
    """

    @enabled [enable_checks: [:index_dropped]]

    test "skip dangers that depend on the size of the table" do
      for database <- [[engine: :postgres, version: 10], [engine: :mysql], nil],
          names <- [[:dumplings], ["dumplings"], [:sauces, "dumplings"]] do
        config = [database: database] ++ @enabled
        assert [] != detect_dangers(@on_size, config)
        assert [] == detect_dangers(@on_size, [small_tables: names] ++ config)
      end

      prefix = String.replace(@on_size, "table(:dumplings)", ~s|table("dumplings", prefix: :a)|)
      assert [] == detect_dangers(prefix, [small_tables: [:dumplings]] ++ @enabled)
    end

    test "don't skip a validation that keeps a small table locked" do
      source_code = """
      create constraint(:dumplings, :a, check: "b > 0", validate: false)
      execute "ALTER TABLE large VALIDATE CONSTRAINT c", ""
      """

      assert [constraint_validated_in_same_migration: 2] ==
               detect_dangers(source_code, small_tables: [:dumplings])
    end

    test "don't skip other dangers" do
      source_code = """
      alter table(:dumplings) do
        remove :size
        add :number, :integer, null: false
        add :details, :json
        modify :g, :integer, null: false, from: :string
        execute "DROP TABLE sauces"
      end
      create index(:dumplings, [:a, :b, :c, :d])
      rename table(:dumplings), :taste, to: :flavour
      rename table(:dumplings), to: table(:momo)
      drop table(:dumplings)
      create index(:dumplings, [:dough], concurrently: true)
      """

      assert [
               column_removed: 2,
               json_column_added: 4,
               column_type_changed: 5,
               not_null_added: 5,
               raw_sql_executed: 6,
               required_column_added: 3,
               many_columns_index: 8,
               column_renamed: 9,
               table_renamed: 10,
               table_dropped: 11,
               index_concurrently_without_disable_migration_lock: 12,
               index_concurrently_without_disable_ddl_transaction: 12,
               index_concurrently_with_other_changes: 12
             ] == detect_dangers(source_code, small_tables: [:dumplings])
    end

    test "don't skip dangers in other tables" do
      for names <- [nil, [], [:sauces], [:Dumplings], ["archive.dumplings"], [:fillings]] do
        assert detect_dangers(@on_size, @enabled) ==
                 detect_dangers(@on_size, [small_tables: names] ++ @enabled)
      end

      source_code = """
      alter table(:dumplings), do: add(:size, :bigserial)
      alter table(:sauces), do: add(:size, :bigserial)
      create index(@table, [:size])
      alter table(@table), do: add(:size, :bigserial)
      create index(:sauces, [:size])
      """

      assert [
               column_volatile_default: 2,
               index_not_concurrently: 3,
               column_volatile_default: 4,
               index_not_concurrently: 5
             ] == detect_dangers(source_code, small_tables: [:dumplings])
    end

    test "raise if they are not a list of names" do
      for names <- [:dumplings, "dumplings", [nil], [1], [["dumplings"]], [{:dumplings, true}]] do
        assert_raise ArgumentError,
                     ~r/invalid :small_tables .*: #{Regex.escape(inspect(names))}/,
                     fn ->
                       detect_dangers(@on_size, small_tables: names)
                     end
      end
    end

    test "have all skipped types listed in README" do
      [_, section] = "README.md" |> File.read!() |> String.split("\n## Small tables\n")
      [section, _] = String.split(section, "\n## Checking `down`\n")
      listed = ~r/^- `(\w+)`$/m |> Regex.scan(section, capture: :all_but_first) |> List.flatten()

      skipped =
        for {type, _line} <-
              detect_dangers(@on_size, [database: [engine: :postgres, version: 10]] ++ @enabled),
            uniq: true,
            do: Atom.to_string(type)

      assert Enum.sort(skipped) == listed
    end
  end

  describe "optional checks" do
    @source_code """
    create table(:dumplings) do
      add :name, :string
      add :dough, :string, null: false
      add :country_code, :string, size: 2
      add :description, :text
      add :tags, {:array, :string}
    end

    alter table(:recipes) do
      add_if_not_exists :name, :string
    end
    """

    test "are turned off by default" do
      assert [] == detect_dangers(@source_code)
    end

    test "detect string columns added" do
      assert [
               string_column_added: 2,
               string_column_added: 3,
               string_column_added: 6,
               string_column_added: 10
             ] == detect_dangers(@source_code, enable_checks: [:string_column_added])
    end

    test "detect indexes dropped" do
      source_code = """
      def up do
        drop index(:dumplings, [:dough], concurrently: true)
        drop_if_exists unique_index(:dumplings, [:size], concurrently: true), mode: :cascade
        create index(:dumplings, [:name], concurrently: true)
      end

      def down do
        drop index(:dumplings, [:name], concurrently: true)
      end

      @disable_ddl_transaction true
      @disable_migration_lock true
      """

      assert [] == detect_dangers(source_code)

      assert [index_dropped: 2, index_dropped: 3] ==
               detect_dangers(source_code, enable_checks: [:index_dropped])
    end

    test "detect indexes dropped if it's not known what is dropped" do
      for code <- [
            "drop(name_index())",
            "drop_if_exists(index)",
            "drop(@index, mode: :cascade)",
            "Enum.each(indexes, &drop/1)",
            "Enum.each(indexes, &drop(&1))"
          ] do
        # There is an index in the migration, so it's not a table
        code = code <> "\nrename index(:dumplings, [:size]), to: \"a\""
        assert [index_dropped: 1] == detect_dangers(code, enable_checks: [:index_dropped]), code
        assert [] == detect_dangers(code), code
      end

      for code <- ["drop constraint(:dumplings, :name)", "Enum.each(list, &create/1)", "drop?(x)"] do
        assert [] == detect_dangers(code, enable_checks: [:index_dropped]), code
      end
    end

    test "detect irreversible migrations" do
      source_code = """
      def change do
        drop constraint(:dumplings, :size_positive)
      end
      """

      assert [] == detect_dangers(source_code)

      assert [migration_not_reversible: 2] ==
               detect_dangers(source_code, enable_checks: [:migration_not_reversible])
    end

    test "detect unused config comments" do
      check = &detect_dangers(&1, [enable_checks: [:config_comment_unused]] ++ &2)

      source_code = """
      # excellent_migrations:safety-assured-for-this-file table_dropped raw_sql_executed
      # excellent_migrations:safety-assured-for-next-line column_removed
      # excellent_migrations:safety-assured-for-next-line column_renamed

      execute "DROP VIEW dumplings"
      # excellent_migrations:safety-assured-for-next-line index_not_concurrently, many_columns_index
      create index(:dumplings, [:dough])
      # excellent_migrations:safety-assured-for-next-line index_not_concurrently
      # excellent_migrations:safety-assured-for-next-line column_type_changed
      :dumplings
      |> index([:dough])
      |> create()
      """

      assert [
               config_comment_unused: 1,
               config_comment_unused: 2,
               config_comment_unused: 3,
               config_comment_unused: 6,
               config_comment_unused: 9
             ] == check.(source_code, [])

      assert [] == detect_dangers(source_code)
      assert [] == check.(source_code, skip_checks: [:config_comment_unused])
    end

    test "don't treat comments of checks that are turned off as unused" do
      source_code = """
      def up do
        # excellent_migrations:safety-assured-for-next-line index_dropped
        drop index(:dumplings, [:dough], concurrently: true)
        # excellent_migrations:safety-assured-for-next-line string_column_added
        alter table(:dumplings), do: add_if_not_exists(:taste, :string)
        # excellent_migrations:safety-assured-for-next-line table_dropped
        drop_if_exists table(:dumplings)
      end
      # excellent_migrations:safety-assured-for-this-file migration_not_reversible
      @disable_ddl_transaction true
      @disable_migration_lock true
      """

      config = [enable_checks: [:config_comment_unused], skip_checks: [:table_dropped]]
      assert [] == detect_dangers(source_code, config)
    end

    test "don't treat comments in code for a rollback as unused" do
      source_code = """
      def up, do: :ok

      def down do
        # excellent_migrations:safety-assured-for-next-line column_removed
        alter table(:dumplings), do: remove(:size)
      end
      """

      assert [] == detect_dangers(source_code, enable_checks: [:config_comment_unused])
    end

    test "treat comments of dangers from other databases and small tables as unused" do
      source_code = """
      # excellent_migrations:safety-assured-for-next-line index_not_concurrently
      create index(:dumplings, [:dough])
      """

      for config <- [[database: [engine: :mysql]], [small_tables: [:dumplings]]] do
        config = [enable_checks: [:config_comment_unused]] ++ config
        assert [config_comment_unused: 1] == detect_dangers(source_code, config)
      end
    end

    test "can hide unused config comments in the whole file" do
      source_code = """
      # excellent_migrations:safety-assured-for-this-file config_comment_unused
      # excellent_migrations:safety-assured-for-this-file table_dropped
      """

      assert [] == detect_dangers(source_code, enable_checks: [:config_comment_unused])
    end

    test "can be repeated" do
      config = [enable_checks: [:string_column_added, :string_column_added]]
      assert [_, _, _, _] = detect_dangers(@source_code, config)
    end

    test "can be skipped" do
      config = [enable_checks: [:string_column_added], skip_checks: [:string_column_added]]
      assert [] == detect_dangers(@source_code, config)
    end

    test "raise if they are unknown" do
      for enabled <- [[:typo], [:index_dropped, :typo], :index_dropped] do
        assert_raise ArgumentError, ~r/invalid :enable_checks/, fn ->
          detect_dangers(@source_code, enable_checks: enabled)
        end
      end
    end
  end

  describe "safety assured for next line above a multi-line pipeline" do
    test "skips danger when the pipeline starts in the next line" do
      assert [] ==
               detect_dangers("""
               # excellent_migrations:safety-assured-for-next-line index_not_concurrently
               :dumplings
               |> index(
                 [:dough],
                 name: :dumplings_dough
               )
               |> create()
               """)

      assert [] ==
               detect_dangers("""
               # excellent_migrations:safety-assured-for-next-line table_dropped
               table(:dumplings)
               |> drop()
               """)

      assert [] ==
               detect_dangers("""
               # excellent_migrations:safety-assured-for-next-line operation_update
               Dumpling
               |> where(dough: nil)
               |> Cookbook.Repo.update_all(set: [dough: "thin"])
               """)

      assert [] ==
               detect_dangers(~S'''
               # excellent_migrations:safety-assured-for-next-line raw_sql_executed
               """
               UPDATE dumplings
               SET dough = 'thin'
               """
               |> execute()
               ''')
    end

    test "skips danger when the dangerous call is in the next line" do
      assert [] ==
               detect_dangers("""
               :dumplings
               |> index([:dough])
               # excellent_migrations:safety-assured-for-next-line index_not_concurrently
               |> create()
               """)
    end

    test "handles comments for many danger types" do
      assert [] ==
               detect_dangers("""
               # excellent_migrations:safety-assured-for-next-line many_columns_index
               # excellent_migrations:safety-assured-for-next-line index_not_concurrently
               :dumplings
               |> index([:dough, :filling, :size, :sauce])
               |> create()
               """)
    end

    test "works together with a comment for the whole file" do
      assert [] ==
               detect_dangers("""
               # excellent_migrations:safety-assured-for-this-file raw_sql_executed
               execute("X")
               # excellent_migrations:safety-assured-for-next-line index_not_concurrently
               :dumplings
               |> index([:dough])
               |> create()
               """)
    end

    test "leaves dangers nested in one line with options given as tuples" do
      source_code = """
      # excellent_migrations:safety-assured-for-next-line column_added_with_default
      sizes()
      |> then(fn _ -> alter(table(:recipes), do: add(:size, :integer, [{:default, 1}])) end)
      """

      assert [column_added_with_default: 3] == detect_dangers(source_code, @old_database)
    end

    test "handles many comments in different places" do
      assert [raw_sql_executed: 7] ==
               detect_dangers("""
               # excellent_migrations:safety-assured-for-next-line raw_sql_executed
               execute("X")
               # excellent_migrations:safety-assured-for-next-line many_columns_index
               # excellent_migrations:safety-assured-for-next-line index_not_concurrently
               create index(:dumplings, [:dough, :filling, :size, :sauce])

               execute("Y")
               """)
    end

    test "leaves dangers from code nested in one line" do
      assert [operation_update: 3] ==
               detect_dangers("""
               # excellent_migrations:safety-assured-for-next-line operation_update
               Repo.update_all(Dumpling, set: [size: 1])
               |> then(fn _ -> Repo.update_all(Recipe, set: [size: 2]) end)
               """)

      for nested <- ["Ecto.Migration.execute(x)", ~S("X" |> execute(\))] do
        assert [raw_sql_executed: 3] ==
                 detect_dangers("""
                 # excellent_migrations:safety-assured-for-next-line raw_sql_executed
                 execute("Y")
                 |> then(fn x -> #{nested} end)
                 """)
      end

      assert [column_added_with_default: 3] ==
               detect_dangers(
                 """
                 # excellent_migrations:safety-assured-for-next-line column_added_with_default
                 sizes()
                 |> then(fn _ -> alter(table(:recipes), do: add(:size, :integer, default: 1)) end)
                 """,
                 @old_database
               )
    end

    test "leaves dangers of other types, from other pipelines and from nested code" do
      assert [index_not_concurrently: 4, index_not_concurrently: 8, raw_sql_executed: 13] ==
               detect_dangers("""
               # excellent_migrations:safety-assured-for-next-line table_dropped
               :dumplings
               |> index([:dough])
               |> create()
               # excellent_migrations:safety-assured-for-next-line table_dropped
               :dumplings
               |> index([:filling])
               |> create()

               # excellent_migrations:safety-assured-for-next-line raw_sql_executed
               queries()
               |> Enum.each(fn query ->
                 execute(query)
               end)
               """)
    end
  end

  defp detect_dangers(source_code, opts \\ []) do
    source_code
    |> Code.string_to_quoted!()
    |> DangersDetector.detect_dangers(source_code, opts)
  end
end
