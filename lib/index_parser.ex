defmodule ExcellentMigrations.IndexParser do
  @moduledoc false
  alias ExcellentMigrations.{NewTables, Options, SqlParser}

  @max_columns 3
  @create_functions [:create, :create_if_not_exists]
  @drop_functions [:drop, :drop_if_exists]
  @functions @create_functions ++ @drop_functions
  @types [:index, :unique_index]

  # Finds dangers in one operation, e.g. `create index(:recipes, [:name])`
  def parse_operation({function, meta, [{type, _, [table, columns | options]} | _]}, new_tables)
      when function in @functions and type in @types do
    index = %{
      function: function,
      type: type,
      columns: columns,
      options: List.first(options),
      new_table?: NewTables.member?(new_tables, {:table, [], [table | options]})
    }

    for danger_type <- [
          not_concurrently(index),
          function in @drop_functions && :index_dropped,
          many_columns?(index) && :many_columns_index
        ],
        danger_type,
        do: {danger_type, meta[:line]}
  end

  # E.g. `drop(name_index())` and `Enum.each(indexes, &drop/1)`, which may drop an index
  def parse_operation({function, meta, [{type, _, _} | _]}, _new_tables)
      when function in @drop_functions and type not in [:constraint, :table],
      do: [index_dropped: meta[:line]]

  def parse_operation({:&, _, [{:/, _, [{function, meta, _}, _arity]}]}, _new_tables)
      when function in @drop_functions,
      do: [index_dropped: meta[:line]]

  def parse_operation(_, _), do: []

  # An index can be defined in a variable, a list or a function, and created somewhere else. It's hard
  # to tell what happens to it, so each such definition is treated as if it was created right there. A
  # false alarm is better than a missed danger.
  def assume_created(ast) do
    Macro.prewalk(ast, fn
      # `create index(...)`, and also `def index(...)`, because a function can have this name too
      {function, meta, [{type, index_meta, args} | rest]}
      when function in [:def, :defp, :rename | @functions] and type in @types ->
        {function, meta, [{type, [{:handled, true} | index_meta], args} | rest]}

      {type, meta, [_table, _columns | _] = args} = index when type in @types ->
        if meta[:handled],
          do: index,
          else: {:create, meta, [{type, [{:handled, true} | meta], args}]}

      code_part ->
        code_part
    end)
  end

  # An index can be changed concurrently only without a transaction and without a lock of migrations.
  # They are disabled for a whole migration, so there is one danger for all of its indexes. Without a
  # transaction other changes are not rolled back if the index fails.
  def parse_migration(ast) do
    {_ast, {line, attributes}} = Macro.prewalk(ast, {nil, []}, &find_concurrent/2)

    missing_attributes =
      for {attribute, danger_type} <- [
            disable_migration_lock: :index_concurrently_without_disable_migration_lock,
            disable_ddl_transaction: :index_concurrently_without_disable_ddl_transaction
          ],
          attribute not in attributes,
          do: danger_type

    other_changes =
      if any?(ast, &unrepeatable?/1), do: [:index_concurrently_with_other_changes], else: []

    if line, do: Enum.map(missing_attributes ++ other_changes, &{&1, line}), else: []
  end

  defp find_concurrent({function, meta, [{type, _, [_, _, options]} | _]} = code_part, acc)
       when function in @functions and type in @types do
    {line, attributes} = acc
    {code_part, {if(concurrently?(options), do: meta[:line], else: line), attributes}}
  end

  defp find_concurrent({attribute, _, [true]} = code_part, {line, attributes}),
    do: {code_part, {line, [attribute | attributes]}}

  defp find_concurrent(code_part, acc), do: {code_part, acc}

  # A value that can't be read from AST, e.g. `Mix.env() != :test`, may be true
  defp concurrently?(options), do: Options.get(options, :concurrently) not in [nil, false]

  # Tells if a change fails when the migration is run again, e.g. `add`, but not `add_if_not_exists`.
  # Raw SQL is not included, because it's reported anyway.
  defp unrepeatable?({:alter, _, [_table, changes]}) do
    any?(changes, &match?({function, _, _} when function in [:add, :remove, :timestamps], &1))
  end

  defp unrepeatable?({:rename, _, [_, _ | _]}), do: true

  defp unrepeatable?({function, _, [{type, _, [_, _ | options]} | _]})
       when function in [:create, :drop] and type in @types,
       do: not concurrently?(List.first(options))

  defp unrepeatable?({function, _, [{type, _, [_ | _]} | _]})
       when function in [:create, :drop] and type in [:constraint, :table],
       do: true

  defp unrepeatable?(_), do: false

  defp any?(ast, fun) do
    {_ast, found?} = Macro.prewalk(ast, false, &{&1, &2 or fun.(&1)})
    found?
  end

  # MySQL blocks writes only for indexes on expressions, so they are marked for `DatabaseConfig`
  defp not_concurrently(index) do
    cond do
      Options.get(index.options, :concurrently) == true or index.new_table? -> nil
      expression?(index.columns) -> :expression_index_not_concurrently
      true -> :index_not_concurrently
    end
  end

  defp many_columns?(%{type: :index, function: function, columns: columns} = index)
       when function in @create_functions and is_list(columns),
       do: length(columns) > @max_columns and !Options.get(index.options, :unique)

  defp many_columns?(_), do: false

  # Tells if a column or any of columns may be an expression
  defp expression?(column) when is_atom(column), do: false
  defp expression?(column) when is_binary(column), do: SqlParser.expression?(column)
  defp expression?(columns) when is_list(columns), do: Enum.any?(columns, &expression?/1)

  # E.g. `desc: "(lower(name))"`
  defp expression?({_direction, column}), do: expression?(column)

  # `[:name] ++ columns` and `[:name | columns]`
  defp expression?({operator, _, [left, right]}) when operator in [:++, :|],
    do: expression?(left) or expression?(right)

  # `~w(name size)a`
  defp expression?({sigil, _, [{:<<>>, _, [columns]}, _]})
       when sigil in [:sigil_w, :sigil_W] and is_binary(columns),
       do: columns |> String.split() |> Enum.any?(&SqlParser.expression?/1)

  defp expression?({sigil, _, [{:<<>>, _, _} = column, _]}) when sigil in [:sigil_s, :sigil_S],
    do: expression?(column)

  # The beginning of `"(#{sql})"` or `"(" <> sql` is enough
  defp expression?({operator, _, [beginning | _]})
       when operator in [:<<>>, :<>] and is_binary(beginning) and beginning != "",
       do: SqlParser.expression?(beginning)

  # A column that can't be read from AST may be an expression
  defp expression?(_), do: true
end
