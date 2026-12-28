defmodule ExcellentMigrations.AstParser do
  @moduledoc false
  @max_columns_for_index 3

  @index_functions [:create, :create_if_not_exists, :drop, :drop_if_exists]
  @index_types [:index, :unique_index]

  @reference_functions [:add, :add_if_not_exists, :modify]

  @serial_types [:smallserial, :serial, :bigserial]

  # They return the same value for all rows, so Postgres doesn't have to rewrite the table
  @stable_sql_functions ~w(
    cast current_time current_timestamp date_trunc localtime localtimestamp now
    statement_timestamp timezone transaction_timestamp
  )

  @repo_insert_operations [:insert, :insert!, :insert_all, :insert_or_update, :insert_or_update!]
  @repo_update_operations [:update, :update!, :update_all]
  @repo_delete_operations [:delete, :delete!, :delete_all]
  @repo_write_operations @repo_insert_operations ++
                           @repo_update_operations ++ @repo_delete_operations

  def parse(ast) do
    traverse_ast(ast, &detect_dangers/1)
  end

  defp traverse_ast(ast, detect_fun) do
    {_ast, dangers} =
      Macro.postwalk(ast, [], fn code_part, acc ->
        new_acc = acc ++ detect_fun.(code_part)
        {code_part, new_acc}
      end)

    dangers
  end

  defp detect_dangers(code_part) do
    detect_index_not_concurrently(code_part) ++
      detect_many_columns_index(code_part) ++
      detect_raw_sql(code_part) ++
      detect_safety_assured(code_part) ++
      detect_column_removed(code_part) ++
      detect_table_dropped(code_part) ++
      detect_table_renamed(code_part) ++
      detect_column_renamed(code_part) ++
      detect_column_added_with_default(code_part) ++
      detect_column_volatile_default(code_part) ++
      detect_column_type_changed(code_part) ++
      detect_column_reference_added(code_part) ++
      detect_not_null_added(code_part) ++
      detect_check_constraint(code_part) ++
      detect_records_modified(code_part) ++
      detect_json_column_added(code_part) ++
      detect_generated_column_added(code_part)
  end

  defp detect_index_not_concurrently({fun_name, location, [{operation, _, [_, _]}]})
       when fun_name in @index_functions and operation in @index_types do
    [{:index_not_concurrently, Keyword.get(location, :line)}]
  end

  defp detect_index_not_concurrently({fun_name, location, [{operation, _, [_, _, options]}]})
       when fun_name in @index_functions and operation in @index_types do
    case get_option(options, :concurrently) do
      true -> []
      _ -> [{:index_not_concurrently, Keyword.get(location, :line)}]
    end
  end

  defp detect_index_not_concurrently(_), do: []

  defp detect_many_columns_index({fun_name, location, [{:index, _, [_, columns, options]}]})
       when fun_name in [:create, :create_if_not_exists] and is_list(columns) do
    cond do
      get_option(options, :unique) ->
        []

      Enum.count(columns) > @max_columns_for_index ->
        [{:many_columns_index, Keyword.get(location, :line)}]

      true ->
        []
    end
  end

  defp detect_many_columns_index({:create, location, [{:index, _, [_, columns]}]})
       when is_list(columns) do
    if Enum.count(columns) > @max_columns_for_index do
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

  defp detect_column_added_with_default({:alter, _, [{:table, _, _}, _]} = ast) do
    traverse_ast(ast, &detect_column_added_with_default_inner/1)
  end

  defp detect_column_added_with_default(_), do: []

  defp detect_column_volatile_default({:alter, _, [{:table, _, _}, _]} = ast) do
    traverse_ast(ast, &detect_volatile_default_on_add_in_alter/1)
  end

  defp detect_column_volatile_default(_), do: []

  # It's an integer column with a default taken from a sequence
  defp detect_volatile_default_on_add_in_alter({fun_name, location, [_, type | _]})
       when fun_name in [:add, :add_if_not_exists] and type in @serial_types do
    [{:column_volatile_default, Keyword.get(location, :line)}]
  end

  defp detect_volatile_default_on_add_in_alter({fun_name, location, [_, _, options]})
       when fun_name in [:add, :add_if_not_exists] and is_list(options) do
    detect_fragment_default(options, location)
  end

  defp detect_volatile_default_on_add_in_alter(_), do: []

  defp detect_fragment_default(options, location) do
    if options |> Keyword.get(:default) |> volatile?() do
      [{:column_volatile_default, Keyword.get(location, :line)}]
    else
      []
    end
  end

  defp volatile?({:fragment, _, [sql]}) when is_binary(sql), do: calls_volatile_function?(sql)

  defp volatile?({:fragment, _, [{sigil, _, [{:<<>>, _, [sql]}, _]}]})
       when sigil in [:sigil_s, :sigil_S] and is_binary(sql),
       do: calls_volatile_function?(sql)

  # SQL that can't be read from AST may be volatile
  defp volatile?({:fragment, _, _}), do: true
  defp volatile?(_), do: false

  defp calls_volatile_function?(sql) do
    sql_without_strings = String.replace(sql, ~r/'(?:[^']|'')*'/, "''")
    sql_without_casts = String.replace(sql_without_strings, ~r/::\s*\w+\s*\(\s*\d[\d\s,]*\)/, "")

    ~r/([\w."]+)\s*\(/
    |> Regex.scan(sql_without_casts, capture: :all_but_first)
    |> Enum.any?(fn [function] -> String.downcase(function) not in @stable_sql_functions end)
  end

  defp detect_column_type_changed({:modify, location, _}) do
    [{:column_type_changed, Keyword.get(location, :line)}]
  end

  defp detect_column_type_changed(_), do: []

  defp detect_column_reference_added({fun_name, location, [_, {:references, _, [_, options]}]})
       when fun_name in @reference_functions do
    if get_option(options, :validate) == false do
      []
    else
      [{:column_reference_added, Keyword.get(location, :line)}]
    end
  end

  defp detect_column_reference_added({fun_name, location, [_, {:references, _, [_, options]}, _]})
       when fun_name in @reference_functions do
    if get_option(options, :validate) == false do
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
    if get_option(options, :null) == false do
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

  defp detect_generated_column_added({:alter, _, [{:table, _, _}, _]} = ast) do
    traverse_ast(ast, &detect_generated_column_added_inner/1)
  end

  defp detect_generated_column_added(_), do: []

  defp detect_generated_column_added_inner({fun_name, location, [_, type | options]})
       when fun_name in [:add, :add_if_not_exists] do
    generated = options |> List.first() |> get_option(:generated)

    if type == :identity or stored_or_identity?(generated) do
      [{:generated_column_added, Keyword.get(location, :line)}]
    else
      []
    end
  end

  defp detect_generated_column_added_inner(_), do: []

  # Virtual generated columns are computed on read, so adding them is safe.
  defp stored_or_identity?(nil), do: false

  defp stored_or_identity?(generated) when is_binary(generated) do
    Regex.match?(~r/\)\s*STORED\b|\bAS\s+IDENTITY\b/i, generated)
  end

  # A string with a sigil or an interpolation
  defp stored_or_identity?(generated), do: generated |> Macro.to_string() |> stored_or_identity?()

  defp detect_check_constraint({:create, location, [{:constraint, _, [_table, _name, options]}]}) do
    if get_option(options, :validate) == false do
      []
    else
      [{:check_constraint_added, Keyword.get(location, :line)}]
    end
  end

  defp detect_check_constraint(_), do: []

  defp detect_records_modified({:., location, [{:__aliases__, _, modules}, operation]})
       when operation in @repo_write_operations do
    if Enum.member?(modules, :Repo) do
      [{danger_type(operation), Keyword.get(location, :line)}]
    else
      []
    end
  end

  defp detect_records_modified(_), do: []

  defp danger_type(op) when op in @repo_insert_operations, do: :operation_insert
  defp danger_type(op) when op in @repo_update_operations, do: :operation_update
  defp danger_type(op) when op in @repo_delete_operations, do: :operation_delete

  defp detect_column_added_with_default_inner({fun_name, location, [_, _, options]})
       when fun_name in [:add, :add_if_not_exists] and is_list(options) do
    if Keyword.has_key?(options, :default) do
      [{:column_added_with_default, Keyword.get(location, :line)}]
    else
      []
    end
  end

  defp detect_column_added_with_default_inner(_), do: []

  defp detect_safety_assured({:@, _, [{:safety_assured, _, [value]}]}) do
    [{:safety_assured, value}]
  end

  defp detect_safety_assured(_), do: []

  # Options may also be a variable, a module attribute or a function call. Their values can't be
  # read from AST, so they are treated as not given.
  defp get_option(options, key) when is_list(options), do: Keyword.get(options, key)
  defp get_option(_options, _key), do: nil
end
