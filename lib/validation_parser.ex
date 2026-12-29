defmodule ExcellentMigrations.ValidationParser do
  @moduledoc false
  alias ExcellentMigrations.SqlParser

  # Finds constraints validated in the same transaction in which any table is changed before. The
  # change locks its table until the end of the transaction, so also during the validation.
  def parse(ast) do
    # Without a transaction each lock is released right after its operation
    if collect(ast, &disabled_transaction/1) == [] do
      # Each function is checked separately, because `up` and `down` don't run together
      bodies = collect(ast, &function_body/1)
      Enum.flat_map(if(bodies == [], do: [ast], else: bodies), &parse_function/1)
    else
      []
    end
  end

  defp disabled_transaction({:disable_ddl_transaction, _, [true]}), do: [true]
  defp disabled_transaction(_), do: []

  defp function_body({definition, _, [_head, [{:do, body} | _]]})
       when definition in [:def, :defp],
       do: [body]

  defp function_body(_), do: []

  defp parse_function(body) do
    {_ast, {_locked?, dangers}} =
      Macro.prewalk(body, {false, []}, fn code_part, acc ->
        {code_part, code_part |> read() |> Enum.reduce(acc, &detect(&1, &2, code_part))}
      end)

    Enum.reverse(dangers)
  end

  defp detect(:locked, {_locked?, dangers}, _), do: {true, dangers}

  defp detect(:validated, {true, dangers}, {_, meta, _}),
    do: {true, [{:constraint_validated_in_same_migration, meta[:line]} | dangers]}

  defp detect(:validated, acc, _), do: acc

  defp read({:alter, _, [_table, _changes]}), do: [:locked]
  defp read({:constraint, _, [_table, _name | _]}), do: [:locked]
  defp read({:execute, _, [sql | _]}), do: read_sql(sql)

  # E.g. `repo().query!(sql)` and `Ecto.Adapters.SQL.query!(repo(), sql)`
  defp read({{:., _, _}, _, args}), do: Enum.flat_map(args, &read_sql/1)

  defp read(_), do: []

  defp read_sql(ast) do
    case SqlParser.read(ast) do
      {:ok, sql} ->
        for [operation] <- Regex.scan(~r/\bNOT\s+VALID\b|\bVALIDATE\s+CONSTRAINT\b/i, sql),
            do: if(operation =~ ~r/^NOT/i, do: :locked, else: :validated)

      :unknown ->
        []
    end
  end

  defp collect(ast, fun) do
    {_ast, acc} = Macro.prewalk(ast, [], &{&1, Enum.reverse(fun.(&1), &2)})
    Enum.reverse(acc)
  end
end
