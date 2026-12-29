defmodule ExcellentMigrations.DefaultParser do
  @moduledoc false
  alias ExcellentMigrations.SqlParser

  # Functions of these modules return values, e.g. `Date.utc_today()`, and not fragments
  @struct_modules [:Date, :DateTime, :Decimal, :NaiveDateTime, :Time]

  # Tells if a default value of a column can be different for each row
  def volatile?(default) do
    case read_fragment(default) do
      {:ok, sql} -> SqlParser.volatile?(sql)
      # It can't be read from AST, so it may be volatile
      :unknown -> true
      :not_fragment -> false
    end
  end

  # Some defaults are not safe in all newer databases, so they are marked for `DatabaseConfig`:
  # - one that can't be read from AST, e.g. a module attribute, may be a volatile fragment
  # - for an expression in parentheses MySQL copies the table. Ecto uses it for maps and structs too.
  def danger_type(default) do
    cond do
      expression?(default) -> :column_added_with_expression_default
      known?(default) -> :column_added_with_default
      true -> :column_added_with_unknown_default
    end
  end

  defp expression?({:%{}, _, _}), do: true

  defp expression?({{:., _, [{:__aliases__, _, [module]}, _function]}, _, _}),
    do: module in @struct_modules

  defp expression?({sigil, _, _}) when sigil in [:sigil_D, :sigil_N, :sigil_T, :sigil_U], do: true

  defp expression?(default) do
    case read_fragment(default) do
      {:ok, sql} -> SqlParser.expression?(sql)
      _ -> false
    end
  end

  defp known?(default) do
    case read_fragment(default) do
      {:ok, _sql} -> true
      :unknown -> false
      :not_fragment -> literal?(default)
    end
  end

  defp read_fragment({:fragment, _, [sql]}) when is_binary(sql), do: {:ok, sql}

  defp read_fragment({:fragment, _, [{sigil, _, [{:<<>>, _, [sql]}, _]}]})
       when sigil in [:sigil_s, :sigil_S] and is_binary(sql),
       do: {:ok, sql}

  defp read_fragment({:fragment, sql}) when is_binary(sql), do: {:ok, sql}
  defp read_fragment({:fragment, _}), do: :unknown
  defp read_fragment({:fragment, _, _}), do: :unknown
  defp read_fragment(_), do: :not_fragment

  defp literal?({:<<>>, _, _}), do: true

  defp literal?({operator, _, [_ | _] = args}) when operator in [:+, :-, :*, :/, :<>, :++],
    do: literal?(args)

  defp literal?({{:., _, [{:__aliases__, _, [module]}, _function]}, _, _}),
    do: module in @struct_modules

  defp literal?({name, _, [{:<<>>, _, _}, modifiers]}) when is_atom(name) and is_list(modifiers),
    do: String.starts_with?(Atom.to_string(name), "sigil_")

  defp literal?({:%{}, _, pairs}), do: literal?(pairs)
  defp literal?({key, value}), do: literal?(key) and literal?(value)
  defp literal?(list) when is_list(list), do: Enum.all?(list, &literal?/1)
  defp literal?(value), do: not is_tuple(value)
end
