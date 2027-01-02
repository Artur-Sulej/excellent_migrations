defmodule ExcellentMigrations.TransactionParser do
  @moduledoc false
  alias ExcellentMigrations.{AstParser, SqlParser}

  # Queries that change data are reported by `AstParser`, no matter if a table is locked
  @reading_functions [:aggregate, :all, :exists?, :one, :one!, :stream]

  # Ecto 3.15 runs them outside of the transaction, so no table is locked then
  @functions_without_transaction [:before_transaction, :after_transaction]

  # Finds operations that may take long in the same transaction in which any table is changed before:
  # validation of constraints and reading data. The change locks its table until the end of the
  # transaction, so also during these operations.
  # All functions are read as one, in the order in which they are written, because data is usually
  # read in a helper function below the one that changes the table.
  def parse(ast) do
    # Without a transaction each lock is released right after its operation
    if collect(ast, &disabled_transaction/1) == [],
      do: ast |> Macro.prewalk(&remove_without_transaction/1) |> find_dangers(),
      else: []
  end

  # If it has its own transaction, tables are locked there too, so then it's left
  defp remove_without_transaction({:def, _, [head | _]} = function) do
    if without_transaction?(head) and collect(function, &own_transaction/1) == [],
      do: nil,
      else: function
  end

  defp remove_without_transaction(code_part), do: code_part

  defp without_transaction?({:when, _, [head | _]}), do: without_transaction?(head)
  defp without_transaction?({name, _, [_repo]}), do: name in @functions_without_transaction
  defp without_transaction?(_), do: false

  defp own_transaction({:., _, [_repo, name]}) when name in [:transaction, :transact], do: [true]
  defp own_transaction(_), do: []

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

  # A part of a longer SQL, e.g. `"UPDATE recipes ... IN (#{@ids})"`
  defp read({{:., _, [Kernel, :to_string]}, _, _}), do: []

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
