defmodule ExcellentMigrations.NewTables do
  @moduledoc false

  # Tables created in the migration have no records and nobody uses them yet, so e.g. adding an
  # index to them is safe. Tables from `create_if_not_exists` may already exist, so they don't count.
  # The same applies to tables created conditionally and to names that other tables are renamed to.
  @conditions [:if, :unless, :case, :cond, :with, :&&, :||, :and, :or]

  def find(ast) do
    {_ast, {created, renamed}} =
      Macro.prewalk(ast, {MapSet.new(), MapSet.new()}, fn
        {:create, _, [{:table, _, [name | options]} | _]} = code_part, {created, renamed} ->
          {code_part, {MapSet.put(created, key(name, options)), renamed}}

        {condition, _, [_ | _]}, acc when condition in @conditions ->
          {nil, acc}

        {:rename, _, [_, [to: {:table, _, [name | options]}]]} = code_part, {created, renamed} ->
          {code_part, {created, MapSet.put(renamed, key(name, options))}}

        code_part, acc ->
          {code_part, acc}
      end)

    created |> MapSet.difference(renamed) |> MapSet.delete(:unknown)
  end

  # `options` is a list with options of a table or an index, or an empty list if there are none
  def member?(new_tables, name, options), do: MapSet.member?(new_tables, key(name, options))

  defp key(name, options) do
    with {:ok, name} <- read(name),
         {:ok, prefix} <- read_prefix(options) do
      {name, prefix}
    else
      :error -> :unknown
    end
  end

  defp read_prefix([]), do: {:ok, nil}

  defp read_prefix([options]) when is_list(options) do
    case Keyword.get(options, :prefix) do
      nil -> {:ok, nil}
      prefix -> read(prefix)
    end
  end

  defp read_prefix(_), do: :error

  defp read(value) when is_atom(value) or is_binary(value), do: {:ok, to_string(value)}
  defp read({:@, _, [{attribute, _, context}]}) when is_atom(context), do: {:ok, {:@, attribute}}
  defp read(_), do: :error
end
