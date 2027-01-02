defmodule ExcellentMigrations.TransactionParser do
  @moduledoc false
  alias ExcellentMigrations.{AstParser, SqlParser}

  # Queries that change data are reported by `AstParser`, no matter if a table is locked
  @reading_functions [:aggregate, :all, :exists?, :one, :one!, :stream]

  # Finds operations that may take long in the same transaction in which any table is changed before:
  # validation of constraints and reading data. The change locks its table until the end of the
  # transaction, so also during these operations.
  # All functions are read as one, in the order in which they are written, because data is usually
  # read in a helper function below the one that changes the table.
  def parse(ast) do
    # Without a transaction each lock is released right after its operation
    if collect(ast, &disabled_transaction/1) == [], do: find_dangers(ast), else: []
  end

  defp disabled_transaction({:disable_ddl_transaction, _, [true]}), do: [true]
  defp disabled_transaction(_), do: []

  defp find_dangers(ast) do
    {_ast, {_locked?, dangers}} =
      Macro.prewalk(ast, {false, []}, fn code_part, acc ->
        {code_part, code_part |> read() |> Enum.reduce(acc, &detect(&1, &2, code_part))}
      end)

    Enum.reverse(dangers)
  end

  defp detect(:locked, {_locked?, dangers}, _), do: {true, dangers}

  defp detect(danger_type, {true, dangers}, {_, meta, _}),
    do: {true, [{danger_type, meta[:line]} | dangers]}

  defp detect(_danger_type, acc, _), do: acc

  defp read({:alter, _, [_table, _changes]}), do: [:locked]
  defp read({:constraint, _, [_table, _name | _]}), do: [:locked]
  defp read({:execute, _, [sql | _]}), do: read_sql(sql)

  # E.g. `repo().query!(sql)`, `Ecto.Adapters.SQL.query!(repo(), sql)` and `repo().all(query)`
  defp read({{:., _, [module, function]}, _, args}) do
    if function in @reading_functions and AstParser.repo?(module, args),
      do: [:query_while_table_locked],
      else: Enum.flat_map(args, &read_sql/1)
  end

  defp read(_), do: []

  defp read_sql(ast) do
    case SqlParser.read(ast) do
      {:ok, sql} ->
        operations = ~r/^\s*SELECT\b|\bNOT\s+VALID\b|\bVALIDATE\s+CONSTRAINT\b/i

        for [operation] <- Regex.scan(operations, sql) do
          case operation |> String.trim() |> String.upcase() |> String.first() do
            "S" -> :query_while_table_locked
            "N" -> :locked
            "V" -> :constraint_validated_in_same_migration
          end
        end

      :unknown ->
        []
    end
  end

  defp collect(ast, fun) do
    {_ast, acc} = Macro.prewalk(ast, [], &{&1, Enum.reverse(fun.(&1), &2)})
    Enum.reverse(acc)
  end
end
