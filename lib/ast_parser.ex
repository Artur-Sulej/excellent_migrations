defmodule ExcellentMigrations.AstParser do
  @moduledoc false
  alias ExcellentMigrations.{NewTables, Options}

  @max_columns_for_index 3

  @index_functions [:create, :create_if_not_exists, :drop, :drop_if_exists]
  @index_types [:index, :unique_index]

  @reference_functions [:add, :add_if_not_exists, :modify]

  @serial_types [:smallserial, :serial, :bigserial, :serial2, :serial4, :serial8]

  # They return the same value for all rows, so Postgres doesn't have to rewrite the table. None of
  # them is volatile in `pg_proc` of Postgres 11-18 (`timezone` has such a variant only for `timetz`).
  @stable_sql_functions ~w(
    abs age btrim cast ceil ceiling coalesce concat concat_ws current_time current_timestamp date
    date_part date_trunc decode encode extract floor format greatest initcap json_array json_build_array
    json_build_object json_object jsonb_build_array jsonb_build_object least left length localtime
    localtimestamp lower lpad make_date make_interval md5 now nullif repeat replace reverse right
    round rpad sha256 statement_timestamp string_to_array substring timezone to_char to_date to_json
    to_jsonb to_timestamp transaction_timestamp trim trunc upper
  )

  # Types with a length or a precision, e.g. `'a'::varchar(10)`, look like functions
  @sql_types ~w(
    bit char character decimal float interval numeric time timestamp timestamptz timetz varbit
    varchar varying
  )

  @not_volatile_sql @stable_sql_functions ++ @sql_types

  @struct_modules [:Date, :DateTime, :Decimal, :NaiveDateTime, :Time]

  @repo_insert_operations [:insert, :insert!, :insert_all, :insert_or_update, :insert_or_update!]
  @repo_update_operations [:update, :update!, :update_all]
  @repo_delete_operations [:delete, :delete!, :delete_all]
  @repo_write_operations @repo_insert_operations ++
                           @repo_update_operations ++ @repo_delete_operations

  def parse(ast) do
    # Each function has its own new tables. The initial ones are for code outside of functions.
    outside = NewTables.find(ast)

    {_ast, {dangers, _}} =
      Macro.traverse(
        ast,
        {[], outside},
        fn
          {:def, _, [_, [{:do, body} | _]]} = function, {dangers, _} ->
            {function, {dangers, NewTables.find(body)}}

          code_part, acc ->
            {code_part, acc}
        end,
        fn code_part, {dangers, new_tables} ->
          new_dangers = dangers ++ detect_dangers(code_part, new_tables)
          new_tables = if match?({:def, _, _}, code_part), do: outside, else: new_tables
          {code_part, {new_dangers, new_tables}}
        end
      )

    dangers
  end

  defp traverse_ast(ast, detect_fun) do
    {_ast, dangers} =
      Macro.postwalk(ast, [], fn code_part, acc ->
        new_acc = acc ++ detect_fun.(code_part)
        {code_part, new_acc}
      end)

    dangers
  end

  defp detect_dangers(code_part, new_tables) do
    detect_index_not_concurrently(code_part, new_tables) ++
      detect_index_dropped(code_part) ++
      detect_many_columns_index(code_part) ++
      detect_raw_sql(code_part) ++
      detect_safety_assured(code_part) ++
      detect_column_removed(code_part) ++
      detect_table_dropped(code_part) ++
      detect_table_renamed(code_part) ++
      detect_column_renamed(code_part) ++
      detect_column_added_to_existing_table(code_part, new_tables) ++
      detect_column_type_changed(code_part) ++
      detect_column_reference_added(code_part) ++
      detect_not_null_added(code_part) ++
      detect_check_constraint(code_part, new_tables) ++
      detect_records_modified(code_part) ++
      detect_json_column_added(code_part) ++
      detect_string_column_added(code_part)
  end

  defp detect_index_not_concurrently(
         {fun_name, location, [{operation, _, [table, columns | options]} | _]},
         new_tables
       )
       when fun_name in @index_functions and operation in @index_types do
    concurrently = options |> List.first() |> Options.get(:concurrently)

    if concurrently == true or NewTables.member?(new_tables, {:table, [], [table | options]}) do
      []
    else
      [{index_danger_type(columns), Keyword.get(location, :line)}]
    end
  end

  defp detect_index_not_concurrently(_, _), do: []

  # MySQL blocks writes only for indexes on expressions, so they are marked for `DatabaseConfig`
  defp index_danger_type(columns) do
    if expression_column?(columns),
      do: :expression_index_not_concurrently,
      else: :index_not_concurrently
  end

  defp expression_column?(column) when is_atom(column), do: false
  defp expression_column?(column) when is_binary(column), do: expression?(column)

  defp expression_column?(columns) when is_list(columns),
    do: Enum.any?(columns, &expression_column?/1)

  # E.g. `desc: "(lower(name))"`
  defp expression_column?({_direction, column}), do: expression_column?(column)

  # `[:name] ++ columns` and `[:name | columns]`
  defp expression_column?({operator, _, [left, right]}) when operator in [:++, :|],
    do: expression_column?(left) or expression_column?(right)

  # `~w(name size)a`
  defp expression_column?({sigil, _, [{:<<>>, _, [columns]}, _]})
       when sigil in [:sigil_w, :sigil_W] and is_binary(columns),
       do: columns |> String.split() |> Enum.any?(&expression?/1)

  defp expression_column?({sigil, _, [{:<<>>, _, _} = column, _]})
       when sigil in [:sigil_s, :sigil_S],
       do: expression_column?(column)

  # The beginning of `"(#{sql})"` or `"(" <> sql` is enough
  defp expression_column?({operator, _, [beginning | _]})
       when operator in [:<<>>, :<>] and is_binary(beginning) and beginning != "",
       do: expression?(beginning)

  # A column that can't be read from AST may be an expression
  defp expression_column?(_), do: true

  defp expression?(sql), do: sql |> String.trim_leading() |> String.starts_with?("(")

  defp detect_index_dropped({fun_name, location, [{operation, _, _} | _]})
       when fun_name in [:drop, :drop_if_exists] and operation in @index_types do
    [{:index_dropped, Keyword.get(location, :line)}]
  end

  defp detect_index_dropped(_), do: []

  defp detect_many_columns_index({fun_name, location, [{:index, _, [_, columns | options]}]})
       when fun_name in [:create, :create_if_not_exists] and is_list(columns) do
    unique? = options |> List.first() |> Options.get(:unique)

    if !unique? && Enum.count(columns) > @max_columns_for_index do
      [{:many_columns_index, Keyword.get(location, :line)}]
    else
      []
    end
  end

  defp detect_many_columns_index(_), do: []

  defp detect_column_removed({fun_name, location, _})
       when fun_name in [:remove, :remove_if_exists] do
    [{:column_removed, Keyword.get(location, :line)}]
  end

  defp detect_column_removed(_), do: []

  defp detect_table_dropped({fun_name, location, [{:table, _, _} | _]})
       when fun_name in [:drop, :drop_if_exists] do
    [{:table_dropped, Keyword.get(location, :line)}]
  end

  defp detect_table_dropped(_), do: []

  defp detect_raw_sql({:execute_file, location, [_ | _]}) do
    [{:raw_sql_executed, Keyword.get(location, :line)}]
  end

  defp detect_raw_sql({:&, _, [{:/, _, [{:execute_file, location, _}, _arity]}]}) do
    [{:raw_sql_executed, Keyword.get(location, :line)}]
  end

  defp detect_raw_sql({:execute, location, _}) do
    [{:raw_sql_executed, Keyword.get(location, :line)}]
  end

  defp detect_raw_sql(_), do: []

  defp detect_table_renamed({:rename, location, [{:table, _, _}, [to: {:table, _, _}]]}) do
    [{:table_renamed, Keyword.get(location, :line)}]
  end

  defp detect_table_renamed(_), do: []

  defp detect_column_renamed({:rename, location, [{:table, _, _}, _, [to: _]]}) do
    [{:column_renamed, Keyword.get(location, :line)}]
  end

  defp detect_column_renamed(_), do: []

  # These operations may rewrite the table, which is safe for tables without records
  defp detect_column_added_to_existing_table({:alter, _, [table, _]} = ast, new_tables) do
    if NewTables.member?(new_tables, table) do
      []
    else
      traverse_ast(ast, &detect_column_added_with_default/1) ++
        traverse_ast(ast, &detect_column_volatile_default/1) ++
        traverse_ast(ast, &detect_generated_column_added/1)
    end
  end

  defp detect_column_added_to_existing_table(_, _), do: []

  # It's an integer column with a default taken from a sequence
  defp detect_column_volatile_default({fun_name, location, [_, type | _]})
       when fun_name in [:add, :add_if_not_exists] and type in @serial_types do
    [{:column_volatile_default, Keyword.get(location, :line)}]
  end

  defp detect_column_volatile_default({fun_name, location, [_, _, options]})
       when fun_name in [:add, :add_if_not_exists] do
    detect_fragment_default(options, location)
  end

  defp detect_column_volatile_default({:timestamps, location, [options]}) do
    detect_fragment_default(options, location)
  end

  defp detect_column_volatile_default(_), do: []

  defp detect_fragment_default(options, location) do
    if options |> Options.get(:default) |> volatile?() do
      [{:column_volatile_default, Keyword.get(location, :line)}]
    else
      []
    end
  end

  # SQL that can't be read from AST may be volatile
  defp volatile?(default) do
    case read_fragment(default) do
      {:ok, sql} -> calls_volatile_function?(sql)
      :unknown -> true
      :not_fragment -> false
    end
  end

  defp read_fragment({:fragment, _, [sql]}) when is_binary(sql), do: {:ok, sql}

  defp read_fragment({:fragment, _, [{sigil, _, [{:<<>>, _, [sql]}, _]}]})
       when sigil in [:sigil_s, :sigil_S] and is_binary(sql),
       do: {:ok, sql}

  defp read_fragment({:fragment, sql}) when is_binary(sql), do: {:ok, sql}
  defp read_fragment({:fragment, _}), do: :unknown
  defp read_fragment({:fragment, _, _}), do: :unknown
  defp read_fragment(_), do: :not_fragment

  defp calls_volatile_function?(sql) do
    sql_without_strings = String.replace(sql, ~r/'(?:[^']|'')*'/, "''")

    cond do
      # `time with time zone` in another time zone is the only volatile variant of a stable function
      Regex.match?(
        ~r/\b(timetz|current_time|time(\s*\(\d+\))?\s+with\s+time\s+zone)\b/i,
        sql_without_strings
      ) and
          Regex.match?(~r/\btimezone\s*\(|\bat\s+time\s+zone\b/i, sql_without_strings) ->
        true

      not String.contains?(sql, "(") ->
        false

      # It's not known where strings end, or a name of a function is hard to recognize
      String.contains?(sql, "\\") or String.contains?(sql_without_strings, ["--", "/*", "$"]) ->
        true

      true ->
        ~r/([\w."]+)\s*\(/u
        |> Regex.scan(sql_without_strings, capture: :all_but_first)
        |> Enum.any?(fn [name] ->
          name = name |> String.downcase() |> String.replace_prefix("pg_catalog.", "")
          name not in @not_volatile_sql
        end)
    end
  end

  defp detect_column_type_changed({:modify, location, _}) do
    [{:column_type_changed, Keyword.get(location, :line)}]
  end

  defp detect_column_type_changed(_), do: []

  defp detect_column_reference_added({fun_name, location, [_, {:references, _, [_, options]}]})
       when fun_name in @reference_functions do
    if Options.get(options, :validate) == false do
      []
    else
      [{:column_reference_added, Keyword.get(location, :line)}]
    end
  end

  defp detect_column_reference_added({fun_name, location, [_, {:references, _, [_, options]}, _]})
       when fun_name in @reference_functions do
    if Options.get(options, :validate) == false do
      []
    else
      [{:column_reference_added, Keyword.get(location, :line)}]
    end
  end

  defp detect_column_reference_added({fun_name, location, [_, {:references, _, _}]})
       when fun_name in @reference_functions do
    [{:column_reference_added, Keyword.get(location, :line)}]
  end

  defp detect_column_reference_added({fun_name, location, [_, {:references, _, _}, _]})
       when fun_name in @reference_functions do
    [{:column_reference_added, Keyword.get(location, :line)}]
  end

  defp detect_column_reference_added(_), do: []

  defp detect_not_null_added({:modify, location, [_, _, options]}) do
    if Options.get(options, :null) == false do
      [{:not_null_added, Keyword.get(location, :line)}]
    else
      []
    end
  end

  defp detect_not_null_added(_), do: []

  defp detect_json_column_added({fun_name, location, [_, :json | _]})
       when fun_name in [:add, :add_if_not_exists] do
    [{:json_column_added, Keyword.get(location, :line)}]
  end

  defp detect_json_column_added(_), do: []

  # If `size` is given, the limit is intentional
  defp detect_string_column_added({fun_name, location, [_, type | options]})
       when fun_name in [:add, :add_if_not_exists] and type in [:string, {:array, :string}] do
    if options |> List.first() |> Options.get(:size) do
      []
    else
      [{:string_column_added, Keyword.get(location, :line)}]
    end
  end

  defp detect_string_column_added(_), do: []

  defp detect_generated_column_added({fun_name, location, [_, type | options]})
       when fun_name in [:add, :add_if_not_exists] do
    generated = options |> List.first() |> Options.get(:generated)

    if type == :identity or stored_or_identity?(generated) do
      [{:generated_column_added, Keyword.get(location, :line)}]
    else
      []
    end
  end

  defp detect_generated_column_added(_), do: []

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

  defp detect_check_constraint(
         {:create, location, [{:constraint, _, [table, _name, options]}]},
         new_tables
       ) do
    if Options.get(options, :validate) == false or
         NewTables.member?(new_tables, {:table, [], [table, options]}) do
      []
    else
      [{:check_constraint_added, Keyword.get(location, :line)}]
    end
  end

  defp detect_check_constraint(_, _), do: []

  defp detect_records_modified({:., location, [{:__aliases__, _, modules}, operation]})
       when operation in @repo_write_operations do
    if Enum.member?(modules, :Repo) do
      [{danger_type(operation), Keyword.get(location, :line)}]
    else
      []
    end
  end

  # Function `repo` from `Ecto.Migration`
  defp detect_records_modified({:., location, [{:repo, _, args}, operation]})
       when args in [nil, []] and operation in @repo_write_operations do
    [{danger_type(operation), Keyword.get(location, :line)}]
  end

  defp detect_records_modified(_), do: []

  defp danger_type(op) when op in @repo_insert_operations, do: :operation_insert
  defp danger_type(op) when op in @repo_update_operations, do: :operation_update
  defp danger_type(op) when op in @repo_delete_operations, do: :operation_delete

  defp detect_column_added_with_default({fun_name, location, [_, _, options]})
       when fun_name in [:add, :add_if_not_exists] do
    detect_default(options, location)
  end

  defp detect_column_added_with_default({:timestamps, location, [options]}) do
    detect_default(options, location)
  end

  defp detect_column_added_with_default(_), do: []

  defp detect_default(options, location) do
    case options |> Options.read() |> Keyword.fetch(:default) do
      {:ok, default} -> [{default_danger_type(default), Keyword.get(location, :line)}]
      :error -> []
    end
  end

  # Some defaults are not safe in all newer databases, so they are marked for `DatabaseConfig`:
  # - one that can't be read from AST, e.g. a module attribute, may be a volatile fragment
  # - for an expression in parentheses MySQL copies the table. Ecto uses it for maps and structs too.
  defp default_danger_type({:%{}, _, _}), do: :column_added_with_expression_default

  defp default_danger_type({{:., _, [{:__aliases__, _, [module]}, _function]}, _, _})
       when module in @struct_modules,
       do: :column_added_with_expression_default

  defp default_danger_type({sigil, _, _}) when sigil in [:sigil_D, :sigil_N, :sigil_T, :sigil_U],
    do: :column_added_with_expression_default

  defp default_danger_type(default) do
    case read_fragment(default) do
      {:ok, sql} ->
        if expression?(sql),
          do: :column_added_with_expression_default,
          else: :column_added_with_default

      :unknown ->
        :column_added_with_unknown_default

      :not_fragment ->
        if literal?(default),
          do: :column_added_with_default,
          else: :column_added_with_unknown_default
    end
  end

  defp literal?({:<<>>, _, _}), do: true

  defp literal?({operator, _, [_ | _] = args}) when operator in [:+, :-, :*, :/, :<>, :++],
    do: literal?(args)

  # They return values, not fragments
  defp literal?({{:., _, [{:__aliases__, _, [module]}, _function]}, _, _})
       when module in @struct_modules,
       do: true

  defp literal?({name, _, [{:<<>>, _, _}, modifiers]}) when is_atom(name) and is_list(modifiers),
    do: String.starts_with?(Atom.to_string(name), "sigil_")

  defp literal?({:%{}, _, pairs}), do: literal?(pairs)
  defp literal?({key, value}), do: literal?(key) and literal?(value)
  defp literal?(list) when is_list(list), do: Enum.all?(list, &literal?/1)
  defp literal?(value), do: not is_tuple(value)

  defp detect_safety_assured({:@, _, [{:safety_assured, _, [value]}]}) do
    [{:safety_assured, value}]
  end

  defp detect_safety_assured(_), do: []
end
