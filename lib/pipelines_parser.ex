defmodule ExcellentMigrations.PipelinesParser do
  @moduledoc false
  alias ExcellentMigrations.{AstNormalizer, AstParser, IndexParser}

  # Returns a map from the line of each call in a pipeline to the line where the pipeline starts.
  # Source code is parsed again, because literals like `:recipes` have no line in a regular AST.
  def parse(source_code) do
    opts = [emit_warnings: false, literal_encoder: &{:ok, {:__block__, &2, [&1]}}]

    case Code.string_to_quoted(source_code, opts) do
      {:ok, ast} ->
        {_ast, start_lines} = Macro.prewalk(ast, %{}, &collect_start_line/2)
        start_lines

      {:error, _} ->
        %{}
    end
  end

  # Code after `result =` can be in a separate line too
  defp collect_start_line({operator, _, [left, {_, meta, args}]} = pipeline, acc)
       when operator in [:|>, :=] do
    # A danger in arguments, e.g. in an anonymous function, is not a part of the pipeline
    if dangerous?(args) do
      {pipeline, acc}
    else
      start_line = left |> first_operand() |> first_line()
      {pipeline, Map.put_new(acc, Keyword.get(meta, :line), start_line)}
    end
  end

  defp collect_start_line(code_part, acc), do: {code_part, acc}

  # Has to find the same dangers as `DangersDetector`
  defp dangerous?(args) do
    args =
      args
      |> unwrap_literals()
      |> AstNormalizer.remove_module_name()
      |> AstNormalizer.expand_pipes()

    AstParser.parse(args) != [] or IndexParser.parse_migration(args) != []
  end

  defp unwrap_literals(ast) do
    Macro.postwalk(ast, fn
      {:__block__, _, [literal]} when not is_tuple(literal) or tuple_size(literal) == 2 -> literal
      code_part -> code_part
    end)
  end

  defp first_operand({:|>, _, [left, _]}), do: first_operand(left)
  defp first_operand(code_part), do: code_part

  defp first_line(ast) do
    {_ast, line} =
      Macro.prewalk(ast, nil, fn
        {_, meta, _} = code_part, acc when is_list(meta) ->
          # An integer is always lower than nil
          {code_part, min(Keyword.get(meta, :line), acc)}

        code_part, acc ->
          {code_part, acc}
      end)

    line
  end
end
