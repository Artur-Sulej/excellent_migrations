defmodule ExcellentMigrations.NewTables do
  @moduledoc false
  alias ExcellentMigrations.Options

  # Tables created in a function have no records and nobody uses them yet, so e.g. adding an index
  # to them is safe. The code must be sure that the table is new, so only `create table` directly in
  # the function body counts. Tables created conditionally, in other functions or with
  # `create_if_not_exists` may already exist. The same applies to names that tables are renamed to.
  def find(function_body) do
    created = for {:create, _, [table | _]} <- statements(function_body), do: key(table)
    renamed = find_renamed(function_body)

    if :unknown in renamed do
      MapSet.new()
    else
      created |> MapSet.new() |> MapSet.difference(MapSet.new(renamed)) |> MapSet.delete(:unknown)
    end
  end

  def member?(new_tables, table), do: MapSet.member?(new_tables, key(table))

  defp statements({:__block__, _, statements}), do: statements
  defp statements(statement), do: [statement]

  defp find_renamed(function_body) do
    {_ast, renamed} =
      Macro.prewalk(function_body, [], fn
        {:rename, _, [{index, _, _}, _]} = code_part, acc when index in [:index, :unique_index] ->
          {code_part, acc}

        # A new name of a table is not a string, so it's an index from a variable
        {:rename, _, [_index, [to: new_name]]} = code_part, acc when is_binary(new_name) ->
          {code_part, acc}

        {:rename, _, [_table, [to: new_table]]} = code_part, acc ->
          {code_part, [key(new_table) | acc]}

        code_part, acc ->
          {code_part, acc}
      end)

    renamed
  end

  defp key({:table, _, [name | options]}) do
    with {:ok, name} <- read(name),
         {:ok, prefix} <- read_prefix(options) do
      {name, prefix}
    else
      :error -> :unknown
    end
  end

  # E.g. a variable or a function call
  defp key(_), do: :unknown

  defp read_prefix([]), do: {:ok, nil}

  defp read_prefix([options]) when is_list(options) do
    case Keyword.get(Options.read(options), :prefix) do
      # The rest of `[{:primary_key, false} | opts]` can't be read, so there may be a prefix
      nil -> if List.keymember?(options, :|, 0), do: :error, else: {:ok, nil}
      prefix -> read(prefix)
    end
  end

  defp read_prefix(_), do: :error

  defp read(value) when is_atom(value) or is_binary(value), do: {:ok, to_string(value)}
  defp read({:@, _, [{attribute, _, context}]}) when is_atom(context), do: {:ok, {:@, attribute}}
  # `prefix/0` from `Ecto.Migration`, which returns the same value during the whole migration
  defp read({:prefix, _, []}), do: {:ok, :prefix}
  defp read(_), do: :error
end
