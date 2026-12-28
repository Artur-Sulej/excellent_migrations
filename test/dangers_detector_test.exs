defmodule ExcellentMigrations.DangersDetectorTest do
  use ExUnit.Case
  alias ExcellentMigrations.DangersDetector

  test "detects dangers in AST" do
    {ast, source_code} = get_ast_and_source("20191026103002_execute_raw_sql.exs")

    assert [{:raw_sql_executed, 3}, {:raw_sql_executed, 7}] ==
             DangersDetector.detect_dangers(ast, source_code)
  end

  test "skips dangers with safety assured" do
    {ast, source_code} =
      get_ast_and_source("20191026103004_execute_raw_sql_with_safety_assured.exs")

    assert [] == DangersDetector.detect_dangers(ast, source_code)
  end

  test "skips dangers with safety assured config comments" do
    {ast, source_code} =
      get_ast_and_source("20191026103009_safety_assured_with_config_comments.exs")

    assert [] == DangersDetector.detect_dangers(ast, source_code)
  end

  test "detects dangers when options are not a literal list" do
    source_code = """
    @opts [concurrently: true]
    create index(:dumplings, [:dough], @opts)
    drop index(:dumplings, [:dough], [concurrently: true] ++ opts())
    """

    ast = Code.string_to_quoted!(source_code)

    assert [index_not_concurrently: 2, index_not_concurrently: 3] ==
             DangersDetector.detect_dangers(ast, source_code)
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
             index_concurrently_without_disable_ddl_transaction: 4
           ] == DangersDetector.detect_dangers(Code.string_to_quoted!(source_code), source_code)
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

  defp detect_dangers(source_code) do
    source_code
    |> Code.string_to_quoted!()
    |> DangersDetector.detect_dangers(source_code)
  end
end
