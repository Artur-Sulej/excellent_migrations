defmodule ExcellentMigrations.ReversibilityParser do
  @moduledoc false

  # Finds operations that Ecto can't reverse in function `change` and functions `up` without `down`.
  # It needs AST with function `down`.
  def parse(ast) do
    case find_modules(ast) do
      [] -> parse_module(ast)
      modules -> modules |> Enum.filter(&migration?/1) |> Enum.flat_map(&parse_module/1)
    end
  end

  # Returns bodies of modules, without modules nested in them
  defp find_modules(ast) do
    collect(ast, fn
      {:defmodule, _, [_name, [do: body]]} -> [remove_modules(body)]
      _ -> []
    end)
  end

  defp remove_modules(ast) do
    Macro.prewalk(ast, fn
      {:defmodule, meta, _} -> {:__block__, meta, []}
      code_part -> code_part
    end)
  end

  # Helper modules may have functions `up` or `change` too
  defp migration?(module_body),
    do: collect(module_body, &if(match?({:use, _, _}, &1), do: [&1], else: [])) != []

  defp parse_module(ast) do
    functions = find_functions(ast)

    cond do
      Keyword.has_key?(functions, :down) -> []
      Keyword.has_key?(functions, :up) -> [{:migration_not_reversible, functions[:up]}]
      Keyword.has_key?(functions, :change) -> collect(ast, &find_irreversible/1)
      true -> []
    end
  end

  defp find_functions(ast) do
    collect(ast, fn
      {:def, meta, [{name, _, args} | _]}
      when name in [:up, :down, :change] and args in [nil, []] ->
        [{name, Keyword.get(meta, :line)}]

      _ ->
        []
    end)
  end

  defp find_irreversible({fun_name, meta, [_]}) when fun_name in [:execute, :execute_file] do
    not_reversible(meta)
  end

  defp find_irreversible({fun_name, meta, [{operation, _, _} | _]})
       when fun_name in [:drop, :drop_if_exists] and operation in [:table, :constraint] do
    not_reversible(meta)
  end

  defp find_irreversible({:alter, _, [{:table, _, _}, _]} = ast) do
    collect(ast, &find_irreversible_in_alter/1)
  end

  defp find_irreversible(_), do: []

  defp find_irreversible_in_alter({:remove, meta, [_column]}), do: not_reversible(meta)

  defp find_irreversible_in_alter({fun_name, meta, args})
       when fun_name in [:add_if_not_exists, :remove_if_exists] and is_list(args) do
    not_reversible(meta)
  end

  defp find_irreversible_in_alter({:modify, meta, [_column, _type | options]}) do
    case options do
      [options] when is_list(options) ->
        if Keyword.has_key?(options, :from), do: [], else: not_reversible(meta)

      _ ->
        not_reversible(meta)
    end
  end

  defp find_irreversible_in_alter(_), do: []

  defp not_reversible(meta), do: [{:migration_not_reversible, Keyword.get(meta, :line)}]

  defp collect(ast, fun) do
    {_ast, acc} = Macro.prewalk(ast, [], fn part, acc -> {part, acc ++ fun.(part)} end)
    acc
  end
end
