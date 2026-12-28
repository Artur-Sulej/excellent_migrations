defmodule ExcellentMigrations.AstNormalizer do
  @moduledoc false

  # Prepares AST of a migration, so that the parsers have less forms of code to match.

  # Rewrites `a |> b(c)` as `b(a, c)`.
  # `Macro.pipe/3` is not used, because it raises on targets that are not calls, e.g. `a |> 1`.
  def expand_pipes(ast) do
    Macro.postwalk(ast, fn
      {:|>, _, [left, {fun, meta, args}]} when is_list(args) -> {fun, meta, [left | args]}
      {:|>, _, [left, {fun, meta, context}]} when is_atom(context) -> {fun, meta, [left]}
      code_part -> code_part
    end)
  end

  # Returns AST without functions `down` and a list with AST of these functions
  def split_down(ast) do
    Macro.prewalk(ast, [], fn
      {:def, meta, [{:down, _, args} | _]} = down, acc when args in [nil, []] ->
        {{:__block__, meta, []}, acc ++ [down]}

      code_part, acc ->
        {code_part, acc}
    end)
  end
end
