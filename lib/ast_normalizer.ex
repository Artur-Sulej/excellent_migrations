defmodule ExcellentMigrations.AstNormalizer do
  @moduledoc false

  # Prepares AST of a migration, so that the parsers have fewer forms of code to match.

  @definitions [:def, :defp, :defmacro, :defmacrop]

  # Values that can be read from AST, apart from literals. Indexes are not here, because they are
  # reported where they are defined, see `IndexParser.assume_created/1`.
  @readable_functions [:constraint, :fragment, :references, :table]

  # They can set a value that is not visible here, so nothing is read then
  @hidden_assignments [:destructure, :put_attribute, :quote, :register_attribute]

  # Checking a very long SQL or list takes long, and the same one can be used many times
  @max_text_size 10_000
  @max_list_size 100

  # Erlang doesn't have longer atoms
  @max_atom_size 255

  # Rewrites `Ecto.Migration.execute(sql)` as `execute(sql)`, also with an alias
  def remove_module_name(ast) do
    names = [[:Ecto, :Migration] | collect(ast, &migration_alias/1)]

    Macro.postwalk(ast, fn
      {{:., _, [{:__aliases__, _, name}, fun]}, meta, args} = call ->
        if name in names, do: {fun, meta, args}, else: call

      code_part ->
        code_part
    end)
  end

  defp migration_alias({:alias, _, [{:__aliases__, _, [:Ecto, :Migration]}]}), do: [[:Migration]]

  defp migration_alias(
         {:alias, _, [{:__aliases__, _, [:Ecto, :Migration]}, [as: {:__aliases__, _, name}]]}
       ),
       do: [name]

  # E.g. `alias Ecto.{Migration, Query}`
  defp migration_alias({:alias, _, [{{:., _, [{:__aliases__, _, [:Ecto]}, :{}]}, _, names}]}),
    do: for({:__aliases__, _, [:Migration]} <- names, do: [:Migration])

  defp migration_alias(_), do: []

  # Replaces module attributes and variables with their values, e.g. `drop @table` with
  # `drop table(:recipes)`. If anything is set more than once, its value is not known.
  def read_values(ast) do
    ast = Macro.postwalk(ast, &read_list/1)
    attributes = ast |> collect(&attribute/1) |> reject_repeated() |> Map.new()
    bound = ast |> collect(&bound_variables/1) |> Enum.frequencies()

    variables =
      for {name, value} <- collect(ast, &variable/1),
          bound[name] == 1,
          into: %{},
          do: {name, value}

    # A value can have other ones, e.g. `table(@name)`. It can have also itself, e.g. `table = table(table)`,
    # so they are replaced only once.
    replace_in_values = fn values ->
      Map.new(values, fn {name, value} ->
        {name, replace_values(value, attributes, variables)}
      end)
    end

    if collect(ast, &hidden_assignment/1) == [],
      do: replace_values(ast, replace_in_values.(attributes), replace_in_values.(variables)),
      else: ast
  end

  defp hidden_assignment({name, _, [_ | _]}) when name in @hidden_assignments, do: [name]
  defp hidden_assignment({:., _, [_module, name]}) when name in @hidden_assignments, do: [name]
  defp hidden_assignment(_), do: []

  # `~w(name size)a` and `[:name] ++ [:size]`
  defp read_list({sigil, _, [{:<<>>, _, [words]}, modifiers]})
       when sigil in [:sigil_w, :sigil_W] and is_binary(words) and is_list(modifiers) do
    words = String.split(words)

    if ?a in modifiers and Enum.all?(words, &(String.length(&1) <= @max_atom_size)),
      do: Enum.map(words, &String.to_atom/1),
      else: words
  end

  defp read_list({:++, _, [left, right]}) when is_list(left) and is_list(right), do: left ++ right
  defp read_list(code_part), do: code_part

  defp attribute({:@, _, [{name, _, [value]}]}), do: [{name, value}]
  defp attribute(_), do: []

  defp variable({:=, _, [{name, _, context}, value]}) when is_atom(context), do: [{name, value}]
  defp variable(_), do: []

  # Names from all patterns: assignments, loops, clauses and arguments of functions. Names of functions are
  # here too, because before Elixir 1.15 they can be called without `()`, like a variable.
  defp bound_variables({operator, _, [pattern, _value]}) when operator in [:=, :<-, :->],
    do: collect(pattern, &name/1)

  defp bound_variables({definition, _, [{name, _, []} | _]}) when definition in @definitions,
    do: [name]

  defp bound_variables({definition, _, [head | _]}) when definition in @definitions,
    do: collect(head, &name/1)

  defp bound_variables(_), do: []

  defp name({name, _, context}) when is_atom(name) and is_atom(context), do: [name]
  defp name(_), do: []

  defp reject_repeated(values) do
    for {name, [value]} <- Enum.group_by(values, &elem(&1, 0), &elem(&1, 1)), do: {name, value}
  end

  # A name of an attribute is hidden during the traversal, so that it's not treated as a variable
  defp replace_values(ast, attributes, variables) do
    hide_name = fn
      {:@, meta, [{name, _, context}]} when is_atom(name) and is_atom(context) ->
        {:@, meta, name}

      code_part ->
        code_part
    end

    replace = fn
      {:@, meta, name} when is_atom(name) ->
        readable_value(attributes, name, {:@, meta, [{name, meta, nil}]})

      {name, _, context} = code_part when is_atom(name) and is_atom(context) ->
        readable_value(variables, name, code_part)

      code_part ->
        code_part
    end

    ast |> Macro.prewalk(hide_name) |> Macro.postwalk(replace)
  end

  defp readable_value(values, name, default) do
    case values do
      %{^name => value} -> if readable?(value), do: value, else: default
      _ -> default
    end
  end

  defp readable?({function, _, [_ | _]}) when function in @readable_functions, do: true

  defp readable?({sigil, _, [{:<<>>, _, [text]}, _]}) when sigil in [:sigil_s, :sigil_S],
    do: readable?(text)

  defp readable?({key, value}), do: readable?(key) and readable?(value)

  defp readable?(list) when is_list(list),
    do: length(list) <= @max_list_size and Enum.all?(list, &readable?/1)

  defp readable?(text) when is_binary(text), do: byte_size(text) <= @max_text_size
  defp readable?(value), do: not is_tuple(value)

  defp collect(ast, fun) do
    {_ast, acc} = Macro.prewalk(ast, [], &{&1, Enum.reverse(fun.(&1), &2)})
    Enum.reverse(acc)
  end

  # Rewrites `a |> b(c)` as `b(a, c)`.
  # `Macro.pipe/3` is not used, because it raises on targets that are not calls, e.g. `a |> 1`.
  def expand_pipes(ast) do
    Macro.postwalk(ast, fn
      {:|>, _, [left, {fun, meta, args}]} when is_list(args) -> {fun, meta, [left | args]}
      {:|>, _, [left, {fun, meta, context}]} when is_atom(context) -> {fun, meta, [left]}
      code_part -> code_part
    end)
  end

  # If it's not known what is dropped, e.g. in `drop(my_table())` or `Enum.each(tables, &drop/1)`, it may be
  # a table. It's an index or a constraint only if the migration has any.
  def assume_dropped_tables(ast) do
    if collect(ast, &index_or_constraint/1) == [],
      do: Macro.postwalk(ast, &assume_dropped_table/1),
      else: ast
  end

  defp index_or_constraint({type, _, [_ | _]}) when type in [:constraint, :index, :unique_index],
    do: [type]

  defp index_or_constraint(_), do: []

  defp assume_dropped_table({:&, _, [{:/, _, [{function, meta, _}, _arity]}]})
       when function in [:drop, :drop_if_exists],
       do: {function, meta, [{:table, meta, [nil]}]}

  defp assume_dropped_table({function, meta, [object | options]})
       when function in [:drop, :drop_if_exists] and not is_tuple(object),
       do: {function, meta, [object | options]}

  defp assume_dropped_table({function, _, [{:table, _, [_ | _]} | _]} = code_part)
       when function in [:drop, :drop_if_exists],
       do: code_part

  defp assume_dropped_table({function, meta, [object | options]})
       when function in [:drop, :drop_if_exists],
       do: {function, meta, [{:table, meta, [object]} | options]}

  defp assume_dropped_table(code_part), do: code_part

  # Removes code that runs only during a rollback: function `down` and `down` in `execute(up, down)`.
  # Function `down` is left if it's also called from other code, because it's not only a rollback then
  def remove_down(ast) do
    ast =
      Macro.prewalk(ast, fn
        # Queries in a captured function are reported together with `execute`, so it has to stay
        {:execute, _, [_up, {:&, _, _}]} = code_part -> code_part
        {:execute, meta, [up, _down]} -> {:execute, meta, [up]}
        code_part -> code_part
      end)

    ast_without_down =
      Macro.prewalk(ast, fn
        {:def, meta, [{:down, _, args} | _]} when args in [nil, []] -> {:__block__, meta, []}
        code_part -> code_part
      end)

    if calls_down?(ast_without_down), do: ast, else: ast_without_down
  end

  defp calls_down?(ast) do
    {_ast, calls?} =
      Macro.prewalk(ast, false, fn
        {:def, _, [{:down, _, _} | body]}, acc -> {body, acc}
        {:down, _, _} = call, _acc -> {call, true}
        {:., _, [_, :down]} = call, _acc -> {call, true}
        code_part, acc -> {code_part, acc}
      end)

    calls?
  end
end
