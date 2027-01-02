defmodule ExcellentMigrations.WaysOfWritingTest do
  # The same operation can be written in many ways, and each danger has to be found in all of them. If you
  # add a danger, add it here too.
  use ExUnit.Case, async: true
  alias ExcellentMigrations.{DangerExplanations, DangersDetector}

  # A value that can be kept somewhere else, and an operation that uses it
  @dangers [
    check_constraint_added: {~s|constraint(:recipes, :a, check: "b > 0")|, "create(VALUE)"},
    column_added_with_default:
      {"1", "alter(table(:recipes), do: add(:a, :integer, default: VALUE))"},
    column_reference_added:
      {"references(:authors)", "alter(table(:recipes), do: add(:a, VALUE))"},
    column_removed: {":size", "alter(table(:recipes), do: remove(VALUE))"},
    column_renamed: {"table(:recipes)", "rename(VALUE, :size, to: :weight)"},
    column_type_changed: {":text", "alter(table(:recipes), do: modify(:a, VALUE))"},
    column_volatile_default:
      {~s|fragment("random()")|, "alter(table(:recipes), do: add(:a, :float, default: VALUE))"},
    generated_column_added:
      {~s|"ALWAYS AS (b) STORED"|, "alter(table(:recipes), do: add(:a, :text, generated: VALUE))"},
    index_dropped: {":recipes", "drop(index(VALUE, [:size]))"},
    index_not_concurrently: {":recipes", "create(index(VALUE, [:size]))"},
    json_column_added: {":json", "alter(table(:recipes), do: add(:a, VALUE))"},
    many_columns_index: {"[:a, :b, :c, :d]", "create(index(:recipes, VALUE))"},
    not_null_added: {"[null: false]", "alter(table(:recipes), do: modify(:a, :text, VALUE))"},
    operation_delete: {~s|"recipes"|, "repo().delete_all(VALUE)"},
    operation_insert: {"[[size: 1]]", ~s|repo().insert_all("recipes", VALUE)|},
    operation_update: {"[set: [size: 1]]", ~s|repo().update_all("recipes", VALUE)|},
    raw_sql_executed: {~s|"DROP TABLE recipes"|, "execute(VALUE)"},
    required_column_added: {"[null: false]", "alter(table(:recipes), do: add(:a, :text, VALUE))"},
    string_column_added: {":string", "alter(table(:recipes), do: add(:a, VALUE))"},
    table_dropped: {"table(:recipes)", "drop(VALUE)"},
    table_renamed: {"table(:recipes)", "rename(VALUE, to: table(:meals))"}
  ]

  # They are about a whole migration, and not about one operation
  @other_types [
    :config_comment_unused,
    :constraint_validated_in_same_migration,
    :index_concurrently_with_other_changes,
    :index_concurrently_without_disable_ddl_transaction,
    :index_concurrently_without_disable_migration_lock,
    :migration_not_reversible,
    :query_while_table_locked
  ]

  # Old enough to report all defaults
  @config [
    database: [engine: :postgres, version: "10"],
    enable_checks: [:index_dropped, :string_column_added]
  ]

  @values [
    directly: {"", "VALUE"},
    "in a module attribute": {"@value VALUE", "@value"},
    "in a variable": {"value = VALUE", "value"}
  ]

  @places [
    directly: "CODE",
    "in a loop": "for _ <- 1..2, do: CODE",
    "in Enum.each": "Enum.each(1..2, fn _ -> CODE end)",
    "in if": "if direction() == :up, do: CODE",
    "in case": "case direction() do\n  :up -> CODE\n  :down -> :ok\nend",
    "in a captured function": "Enum.each(1..2, &(CODE && &1))",
    "between flushes": "flush()\nCODE\nflush()"
  ]

  @calls [:directly, :module, :alias, :pipe]

  test "all types of dangers are tested" do
    assert Enum.sort(Keyword.keys(@dangers) ++ @other_types) ==
             Enum.sort(DangerExplanations.types())
  end

  for {type, {value, operation}} <- @dangers do
    test "#{type} is found in all ways of writing it" do
      for {value_name, {definition, used_value}} <- @values,
          {place_name, place} <- @places,
          call <- @calls do
        definition = String.replace(definition, "VALUE", unquote(value))
        value = String.replace(used_value, "VALUE", unquote(value))
        code = String.replace(unquote(operation), "VALUE", value)
        source_code = "#{definition}\n#{String.replace(place, "CODE", code)}"

        types =
          source_code
          |> Code.string_to_quoted!()
          |> change_calls(call)
          |> DangersDetector.detect_dangers(source_code, @config)
          |> Keyword.keys()

        # It has to be reported, and only once
        assert [unquote(type)] == Enum.filter(types, &(&1 == unquote(type))),
               "value #{value_name}, operation #{place_name}, call: #{call}\n\n#{source_code}"
      end
    end
  end

  @functions [:alter, :create, :drop, :execute, :rename]

  defp change_calls(ast, :directly), do: ast

  # `Ecto.Migration.drop(...)`
  defp change_calls(ast, :module), do: add_module(ast, [:Ecto, :Migration])

  # `M.drop(...)`
  defp change_calls(ast, :alias) do
    definition = quote do: alias(Ecto.Migration, as: M)
    {:__block__, [], [definition, add_module(ast, [:M])]}
  end

  # `table(:recipes) |> drop()`
  defp change_calls(ast, :pipe) do
    Macro.postwalk(ast, fn
      {function, meta, [first | rest]} when function in @functions ->
        {:|>, meta, [first, {function, meta, rest}]}

      {{:., _, _} = function, meta, [first | rest]} ->
        {:|>, meta, [first, {function, meta, rest}]}

      code_part ->
        code_part
    end)
  end

  defp add_module(ast, name) do
    Macro.postwalk(ast, fn
      {function, meta, [_ | _] = args} when function in @functions ->
        {{:., meta, [{:__aliases__, meta, name}, function]}, meta, args}

      code_part ->
        code_part
    end)
  end
end
