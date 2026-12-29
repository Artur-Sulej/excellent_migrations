defmodule ExcellentMigrations.ReversibilityParserTest do
  use ExUnit.Case, async: true
  alias ExcellentMigrations.ReversibilityParser

  test "detects up without down" do
    assert [migration_not_reversible: 1] == parse("def up, do: create(table(:recipes))")
    assert [] == parse("def up, do: drop(table(:recipes))\ndef down, do: :ok")
    assert [migration_not_reversible: 1] == parse("def up, do: helper()\ndef down(x), do: x")
    assert [migration_not_reversible: 1] == parse("def up, do: helper()\ndef helper, do: :ok")
  end

  test "detects operations in change that Ecto can't reverse" do
    for operation <- [
          ~s|execute("DROP EXTENSION citext")|,
          ~s|execute_file("up.sql")|,
          ~s|drop table(:recipes)|,
          ~s|drop_if_exists table(:recipes), mode: :cascade|,
          ~s|drop constraint(:recipes, :size_positive)|
        ] do
      assert [migration_not_reversible: 2] == parse_change(operation), operation
    end

    for operation <- [
          ~s|remove :size|,
          ~s|remove_if_exists :size|,
          ~s|remove_if_exists :size, :integer|,
          ~s|add_if_not_exists :size, :integer|,
          ~s|modify :size, :integer|,
          ~s|modify :size, :integer, null: false|
        ] do
      assert [migration_not_reversible: 3] == parse_change_in_alter(operation), operation
    end
  end

  test "does not detect operations in change that Ecto can reverse" do
    for operation <- [
          ~s|execute("CREATE EXTENSION citext", "DROP EXTENSION citext")|,
          ~s|execute_file("up.sql", "down.sql")|,
          ~s|create table(:recipes)|,
          ~s|create_if_not_exists table(:recipes)|,
          ~s|rename table(:recipes), to: table(:dishes)|,
          ~s|rename table(:recipes), :size, to: :weight|,
          ~s|drop index(:recipes, [:size])|,
          ~s|create constraint(:recipes, :size_positive, check: "size > 0")|
        ] do
      assert [] == parse_change(operation), operation
    end

    for operation <- [
          ~s|add :size, :integer|,
          ~s|remove :size, :integer|,
          ~s|remove :size, :integer, default: 0|,
          ~s|modify :size, :integer, from: :string|
        ] do
      assert [] == parse_change_in_alter(operation), operation
    end
  end

  test "checks each module separately" do
    assert [migration_not_reversible: 9] ==
             parse("""
             defmodule CreateRecipes do
               use Ecto.Migration
               def up, do: create(table(:recipes))
               def down, do: drop(table(:recipes))
             end

             defmodule DropDishes do
               use Ecto.Migration
               def change, do: drop(table(:dishes))
             end
             """)
  end

  test "ignores functions of nested helper modules" do
    source_code = fn operation, helper ->
      """
      defmodule Recipes do
        use Ecto.Migration
        defmodule Helper, do: #{helper}
        def change, do: #{operation}
      end
      """
    end

    execute = ~s|execute("DROP TABLE recipes")|
    assert [migration_not_reversible: 4] == parse(source_code.(execute, "def(down, do: :ok)"))
    assert [] == parse(source_code.("create(table(:recipes))", "def(up, do: :ok)"))
  end

  test "does not detect anything in code without migration functions" do
    assert [] == parse(~s|execute("DROP TABLE recipes")|)
  end

  defp parse_change(operation), do: parse("def change do\n#{operation}\nend")

  defp parse_change_in_alter(operation) do
    parse_change("alter table(:recipes) do\n#{operation}\nend")
  end

  defp parse(source_code) do
    source_code |> Code.string_to_quoted!() |> ReversibilityParser.parse()
  end
end
