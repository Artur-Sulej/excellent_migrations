defmodule ExcellentMigrations.AstNormalizerTest do
  use ExUnit.Case, async: true
  alias ExcellentMigrations.DangersDetector

  describe "values from module attributes and variables" do
    test "are read in each place" do
      for {value, code, type} <- [
            {"table(:recipes)", "drop VALUE", :table_dropped},
            {"table(:recipes)", "rename VALUE, to: table(:a)", :table_renamed},
            {"table(:recipes)", "rename VALUE, :a, to: :b", :column_renamed},
            {"references(:authors)", "alter table(:a), do: add(:b, VALUE)",
             :column_reference_added},
            {":json", "alter table(:a), do: add(:b, VALUE)", :json_column_added},
            {"[null: false]", "alter table(:a), do: add(:b, :text, VALUE)",
             :required_column_added},
            {"false", "alter table(:a), do: add(:b, :text, null: VALUE)", :required_column_added},
            {"~s|random()|", "alter table(:a), do: add(:b, :float, default: fragment(VALUE))",
             :column_volatile_default},
            {"constraint(:a, :b, check: \"c\")", "create VALUE", :check_constraint_added},
            {"~w(a b c d)a", "create index(:a, VALUE, concurrently: true)", :many_columns_index},
            {"[:a, :b] ++ [:c, :d]", "create index(:a, VALUE, concurrently: true)",
             :many_columns_index}
          ] do
        for name <- ["@value", "value"] do
          definition = if name == "@value", do: "@value #{value}", else: "value = #{value}"
          code = "#{definition}\n#{String.replace(code, "VALUE", name)}"
          assert {type, 2} in detect(code), code
        end
      end
    end

    test "tell that an operation is safe" do
      for {value, code} <- [
            {"\"SELECT 1\"", "repo().query!(VALUE)"},
            {"~s(SELECT 1)", "repo().query!(VALUE)"},
            {"\"SET lock_timeout TO '5s'\"", "execute(VALUE)"},
            {"fragment(\"now()\")", "alter table(:a), do: add(:b, :date, default: VALUE)"},
            {"[null: true]", "alter table(:a), do: timestamps(VALUE)"}
          ] do
        assert [] == detect("@value #{value}\n#{String.replace(code, "VALUE", "@value")}"), code
        assert [] == detect("value = #{value}\n#{String.replace(code, "VALUE", "value")}"), code
      end
    end

    # Otherwise a danger could be hidden by a value from another place
    test "are not known if the name is used more than once" do
      for code <- [
            "sql = \"SELECT 1\"\nEnum.each(queries, fn sql -> execute(sql) end)",
            "sql = \"SELECT 1\"\nfor sql <- queries, do: execute(sql)",
            "sql = \"SELECT 1\"\nsql = sql <> other\nexecute(sql)",
            "sql = \"SELECT 1\"\n{:ok, sql} = read()\nexecute(sql)",
            "sql = \"SELECT 1\"\ncase read() do\n  sql -> execute(sql)\nend",
            "sql = \"SELECT 1\"\nwith {:ok, %{a: [sql | _]}} <- read(), do: execute(sql)",
            "def up, do: sql = \"SELECT 1\"\ndefp run(sql), do: execute(sql)",
            "def up, do: sql = \"SELECT 1\"\ndefp run(%{a: sql}) when is_binary(sql), do: execute(sql)",
            "sql = if x, do: \"SELECT 1\", else: \"DROP TABLE a\"\nexecute(sql)",
            "sql = \"SELECT \#{x}\"\nexecute(sql)",
            "@sql \"SELECT 1\"\nexecute(@sql)\n@sql \"DROP TABLE a\"\nexecute(@sql)",
            "@sql read()\nexecute(@sql)",
            "def up, do: sql = \"SELECT 1\"\ndefp sql(), do: \"DROP TABLE a\"\ndef run, do: execute(sql)"
          ] do
        assert [_ | _] = dangers = detect(code), code
        assert Keyword.keys(dangers) |> Enum.uniq() == [:raw_sql_executed], code
      end
    end
  end

  test "values are not read if they can be set in a way that is not visible" do
    for code <- [
          "@sql \"SELECT 1\"\nModule.put_attribute(__MODULE__, :sql, \"DROP TABLE a\")\nexecute(@sql)",
          "def a, do: sql = \"SELECT 1\"\ndestructure([sql], read())\nexecute(sql)",
          "def a, do: sql = \"SELECT 1\"\nquote bind_quoted: [sql: read()], do: execute(sql)"
        ] do
      assert [raw_sql_executed: _] = detect(code), code
    end
  end

  # Without it the check would use all memory, e.g. in an editor while the code is being written
  test "values that have themselves are replaced only once" do
    for definition <- [
          "@table table(@table)",
          "@table table(@name)\n@name table(@table)",
          "table = table(table)"
        ] do
      name = if definition =~ "@", do: "@table", else: "table"
      assert [table_dropped: _] = detect("#{definition}\ndrop #{name}"), definition
    end

    assert [table_dropped: 3] == detect("@name :a\n@table table(@name)\ndrop @table")
  end

  test "strange code doesn't raise" do
    word = String.duplicate("a", 300)
    assert [index_not_concurrently: 1] == detect("create index(:a, ~w(#{word})a)")
  end

  # The line of the value is inside of SQL, so no comment could hide it
  test "a value inside of a longer SQL is not reported separately" do
    code =
      "alter table(:a), do: remove(:b)\nexecute(\"\"\"\nUPDATE a SET c = 1 WHERE id IN (\#{@ids})\n\"\"\")"

    assert [column_removed: 2, raw_sql_executed: 3] ==
             detect("@ids \"SELECT id FROM b\"\n" <> code)
  end

  test "an alias of Ecto.Migration is recognized" do
    for {definition, name} <- [
          {"alias Ecto.Migration", "Migration"},
          {"alias Ecto.Migration, as: M", "M"},
          {"alias Ecto.{Migration, Query}", "Migration"},
          {"", "Ecto.Migration"}
        ] do
      assert [table_dropped: 2] == detect("#{definition}\n#{name}.drop(#{name}.table(:recipes))")
    end
  end

  test "something unknown that is dropped may be a table" do
    for code <- [
          "drop my_table()",
          "drop_if_exists my_table(), mode: :cascade",
          "Enum.each(tables, &drop/1)",
          "Enum.each(tables, &drop(&1))",
          "for t <- tables(), do: drop(t)"
        ] do
      assert [table_dropped: 1] == detect(code), code
      assert [] == detect("#{code}\ndrop constraint(:recipes, :a)"), code
    end
  end

  defp detect(code),
    do:
      code
      |> Code.string_to_quoted!()
      |> DangersDetector.detect_dangers(code, database: [engine: :postgres])
end
