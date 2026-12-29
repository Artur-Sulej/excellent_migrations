defmodule ExcellentMigrations.AstNormalizer do
  @moduledoc false

  # Prepares AST of a migration, so that the parsers have fewer forms of code to match.

  # Rewrites `Ecto.Migration.execute(sql)` as `execute(sql)`
  def remove_module_name(ast) do
    Macro.postwalk(ast, fn
      {{:., _, [{:__aliases__, _, [:Ecto, :Migration]}, fun]}, meta, args} -> {fun, meta, args}
      code_part -> code_part
    end)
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
