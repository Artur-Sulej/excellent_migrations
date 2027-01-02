defmodule ExcellentMigrations.AstParser do
  @moduledoc false

  alias ExcellentMigrations.{
    DefaultParser,
    IndexParser,
    NewTables,
    Options,
    SmallTables,
    SqlParser
  }

  @add_functions [:add, :add_if_not_exists]
  @drop_functions [:drop, :drop_if_exists]
  @remove_functions [:remove, :remove_if_exists]

  @serial_types [:smallserial, :serial, :bigserial, :serial2, :serial4, :serial8]
  @string_types [:string, {:array, :string}]
  @json_types [:json, {:array, :json}]

  @repo_operations [
    operation_insert: [:insert, :insert!, :insert_all, :insert_or_update, :insert_or_update!],
    operation_update: [:update, :update!, :update_all],
    operation_delete: [:delete, :delete!, :delete_all]
  ]

  @query_functions [:query, :query!, :query_many, :query_many!]

  # These modules have functions like `update!` too. Any other module is treated as a repo.
  @other_modules [[:Keyword], [:List], [:Map], [:MapSet]]

  # They are dangerous only because they take long in a large table
  @depending_on_size [
    :check_constraint_added,
    :column_added_with_default,
    :column_added_with_expression_default,
    :column_added_with_unknown_default,
    :column_reference_added,
    :column_volatile_default,
    :expression_index_not_concurrently,
    :generated_column_added,
    :index_dropped,
    :index_not_concurrently
  ]

  # Finds dangers in single operations
  def parse(ast, small_tables \\ []) do
    ast = remove_executed_queries(ast)

    # Each function has its own new tables. The initial ones are for code outside of functions.
    outside = NewTables.find(ast)

    enter = fn
      {:def, _, [_, [{:do, body} | _]]} = function, {dangers, _, small?} ->
        {function, {dangers, NewTables.find(body), small?}}

      {:alter, _, _} = alter, {dangers, new_tables, _} ->
        {alter, {dangers, new_tables, SmallTables.changed?(small_tables, alter)}}

      code_part, acc ->
        {code_part, acc}
    end

    leave = fn code_part, {dangers, new_tables, small?} ->
      detected = detect(code_part, new_tables)

      detected =
        if small? or SmallTables.changed?(small_tables, code_part),
          do: Enum.reject(detected, fn {type, _line} -> type in @depending_on_size end),
          else: detected

      new_tables = if match?({:def, _, _}, code_part), do: outside, else: new_tables
      small? = small? and not match?({:alter, _, _}, code_part)
      {code_part, {Enum.reverse(detected, dangers), new_tables, small?}}
    end

    {_ast, {dangers, _, _}} = Macro.traverse(ast, {[], outside, false}, enter, leave)
    Enum.reverse(dangers)
  end

  defp detect({:alter, _, [table, _]} = ast, new_tables) do
    # It's safe if the table has no records
    if NewTables.member?(new_tables, table), do: [], else: detect_added_columns(ast)
  end

  defp detect({:create, meta, [{:constraint, _, [table, _name, options]}]}, new_tables) do
    if Options.get(options, :validate) == false or
         NewTables.member?(new_tables, {:table, [], [table, options]}),
       do: [],
       else: danger(:check_constraint_added, meta)
  end

  defp detect({function, meta, [_, type | options]}, _) when function in @add_functions do
    options = List.first(options)

    reference(type, meta) ++
      danger(type in @json_types && :json_column_added, meta) ++
      danger(string_without_size?(type, options) && :string_column_added, meta)
  end

  defp detect({:modify, meta, args}, _) do
    type = if is_list(args), do: Enum.at(args, 1)
    options = if is_list(args), do: Enum.at(args, 2)

    changed? = not same_type?(type, options)

    danger(changed? and :column_type_changed, meta) ++
      danger(changed? and type in @json_types and :json_column_added, meta) ++
      reference(type, meta) ++
      danger(Options.get(options, :null) == false && :not_null_added, meta)
  end

  defp detect({function, meta, _}, _) when function in @remove_functions,
    do: danger(:column_removed, meta)

  defp detect({function, meta, [{:table, _, _} | _]}, _) when function in @drop_functions,
    do: danger(:table_dropped, meta)

  defp detect({:rename, _, [{index, _, _}, _]}, _) when index in [:index, :unique_index], do: []

  # A new name of an index is a string
  defp detect({:rename, meta, [_table, [to: new_table]]}, _) when not is_binary(new_table),
    do: danger(:table_renamed, meta)

  defp detect({:rename, meta, [_table, _column, [to: _]]}, _), do: danger(:column_renamed, meta)

  defp detect({:execute, meta, args}, _) do
    safe? = is_list(args) and Enum.all?(args, &SqlParser.safe?/1)
    danger(not safe? and :raw_sql_executed, meta)
  end

  defp detect({:execute_file, meta, [_ | _]}, _), do: danger(:raw_sql_executed, meta)

  defp detect({:&, _, [{:/, _, [{:execute_file, meta, _}, _arity]}]}, _),
    do: danger(:raw_sql_executed, meta)

  defp detect({{:., meta, [module, function]}, _, args}, _) when function in @query_functions do
    # The first argument of functions from `Ecto.Adapters.SQL` is a repo
    sql = if sql_adapter?(module), do: Enum.at(args, 1), else: List.first(args)
    query? = changes_data?(module, args)
    danger(query? and not SqlParser.safe?(sql) and :raw_sql_executed, meta)
  end

  defp detect({{:., meta, [module, operation]}, _, args}, _) do
    for {danger_type, operations} <- @repo_operations,
        operation in operations,
        changes_data?(module, args),
        do: {danger_type, meta[:line]}
  end

  # E.g. `&@repo.insert!/1`, where the clauses above don't see any arguments
  defp detect(
         {:&, _, [{:/, _, [{{:., _, [module, _]} = function, meta, []}, arity]}]},
         new_tables
       )
       when is_integer(arity) and arity > 0 do
    # Functions of modules are detected no matter if there are any arguments
    if match?({:__aliases__, _, _}, module) or repo?(module, []),
      do: [],
      else: detect({function, meta, [nil]}, new_tables)
  end

  defp detect(operation, new_tables), do: IndexParser.parse_operation(operation, new_tables)

  # Added columns that rewrite the whole table or fail if it has any rows
  defp detect_added_columns(ast) do
    columns = collect(ast, &added_column/1)

    with_default =
      for %{default: {:ok, default}, meta: meta} <- columns,
          do: {DefaultParser.danger_type(default), meta[:line]}

    volatile = for c <- columns, volatile?(c), do: {:column_volatile_default, c.meta[:line]}
    generated = for c <- columns, generated?(c), do: {:generated_column_added, c.meta[:line]}
    required = for c <- columns, required?(c), do: {:required_column_added, c.meta[:line]}
    with_default ++ volatile ++ generated ++ required
  end

  defp added_column({function, meta, [_, type | options]}) when function in @add_functions,
    do: [column(meta, type, List.first(options))]

  defp added_column({:timestamps, meta, args}) do
    options = if is_list(args), do: List.first(args)
    null = options |> Options.read() |> Keyword.get(:null, false)
    [%{column(meta, nil, options) | generated: nil, not_null?: null == false}]
  end

  defp added_column(_), do: []

  defp column(meta, type, options) do
    %{
      meta: meta,
      type: type,
      default: options |> Options.read() |> Keyword.fetch(:default),
      generated: Options.get(options, :generated),
      not_null?:
        Options.get(options, :null) == false or Options.get(options, :primary_key) == true
    }
  end

  # A serial column is an integer with a default taken from a sequence
  defp volatile?(%{type: type}) when type in @serial_types, do: true
  defp volatile?(%{default: {:ok, default}}), do: DefaultParser.volatile?(default)
  defp volatile?(_), do: false

  defp generated?(%{type: :identity}), do: true
  defp generated?(%{generated: generated}), do: stored_or_identity?(generated)

  defp stored_or_identity?(nil), do: false

  # Virtual generated columns are computed on read, so adding them is safe.
  defp stored_or_identity?(generated) when is_binary(generated) do
    Regex.match?(~r/\)\s*(STORED|PERSISTENT|PERSISTED)\b|\bAS\s+IDENTITY\b/i, generated)
  end

  defp stored_or_identity?({sigil, _, [{:<<>>, _, [generated]}, _]})
       when sigil in [:sigil_s, :sigil_S],
       do: stored_or_identity?(generated)

  # It can't be read from AST, so it's safe only if visible parts say so
  defp stored_or_identity?(generated) do
    code = Macro.to_string(generated)

    Regex.match?(~r/\b(STORED|PERSISTENT|PERSISTED|IDENTITY)\b/i, code) or
      not Regex.match?(~r/\bVIRTUAL\b/i, code)
  end

  # Existing rows have no value for it. Columns that get it on their own are not reported.
  defp required?(%{type: type}) when type in [:identity | @serial_types], do: false
  defp required?(%{generated: generated}) when generated != nil, do: false

  defp required?(%{default: default} = column),
    do: column.not_null? and default in [:error, {:ok, nil}]

  # Tells if option `from` shows that only `NULL`, a default, a comment or a reference is changed.
  # Options that can't be read from the code may have e.g. a size.
  defp same_type?(type, options) do
    {old_type, old_options} =
      case Options.get(options, :from) do
        {type, options} when is_list(options) -> {type, options}
        type -> {type, []}
      end

    old_type != nil and Keyword.keyword?(options) and Keyword.keyword?(old_options) and
      column_type(type, options) == column_type(old_type, old_options)
  end

  # Returns everything that has an impact on the type, e.g. also its size
  defp column_type(type, options) do
    options = Keyword.drop(options, [:comment, :default, :from, :null])

    Macro.prewalk({referenced_type(type), Enum.sort(options)}, fn code_part ->
      Macro.update_meta(code_part, fn _ -> [] end)
    end)
  end

  defp referenced_type({:references, _, [_table]}), do: :reference

  defp referenced_type({:references, _, [_table, options]} = reference) do
    if Keyword.keyword?(options), do: options[:type] || :reference, else: reference
  end

  defp referenced_type(type), do: type

  defp reference({:references, _, args}, meta) do
    options = if is_list(args), do: Enum.at(args, 1)
    danger(Options.get(options, :validate) != false && :column_reference_added, meta)
  end

  defp reference(_type, _meta), do: []

  # If `size` is given, the limit is intentional
  defp string_without_size?(type, options),
    do: type in @string_types and !Options.get(options, :size)

  defp changes_data?({:__aliases__, _, name}, _args), do: name not in @other_modules
  defp changes_data?(module, args), do: repo?(module, args)

  # Tells if a function is called on a repo. Either its name ends with `Repo`, or it's anything else than
  # a module, e.g. `repo()`, `@repo` or a variable, like in `after_transaction(repo)`.
  def repo?({:__aliases__, _, modules}, _args),
    do: Enum.any?(modules, &(is_atom(&1) and String.ends_with?(Atom.to_string(&1), "Repo")))

  def repo?({:repo, _, arguments}, _args) when arguments in [nil, []], do: true
  def repo?({:__MODULE__, _, _}, _args), do: false
  # Without arguments it can be a field of a map, e.g. `recipe.update`
  def repo?(module, args), do: is_tuple(module) and args != []

  # `Ecto.Adapters.SQL`, also with an alias, or a driver, which gets a connection first
  defp sql_adapter?({:__aliases__, _, modules}),
    do: List.last(modules) in [:SQL, :Postgrex, :MyXQL]

  defp sql_adapter?(_), do: false

  # `execute` is reported as a whole, so raw queries in functions given to it, e.g.
  # `execute(&up/0, &down/0)`, are not reported again
  defp remove_executed_queries(ast) do
    executed =
      collect(ast, fn
        {:execute, _, [_ | _] = args} ->
          for {:&, _, [{:/, _, [{name, _, _}, _]}]} <- args, do: name

        _ ->
          []
      end)

    Macro.prewalk(ast, fn
      {:execute, meta, [_ | _] = args} ->
        {:execute, meta, remove_queries(args)}

      {definition, meta, [{name, _, _} = head, body]} = function
      when definition in [:def, :defp] ->
        if name in executed, do: {definition, meta, [head, remove_queries(body)]}, else: function

      code_part ->
        code_part
    end)
  end

  defp remove_queries(ast) do
    Macro.prewalk(ast, fn
      {{:., _, [_, function]}, meta, args} when function in @query_functions ->
        {:__block__, meta, args}

      code_part ->
        code_part
    end)
  end

  # `false` is a result of a condition, e.g. `type == :json && :json_column_added`
  defp danger(false, _meta), do: []
  defp danger(danger_type, meta), do: [{danger_type, meta[:line]}]

  defp collect(ast, fun) do
    {_ast, acc} = Macro.postwalk(ast, [], &{&1, Enum.reverse(fun.(&1), &2)})
    Enum.reverse(acc)
  end
end
