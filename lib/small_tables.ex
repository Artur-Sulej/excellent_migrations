defmodule ExcellentMigrations.SmallTables do
  @moduledoc false

  # Reads names from config option `small_tables`
  def read(nil), do: []

  def read(names) do
    if is_list(names) and Enum.all?(names, &name?/1),
      do: Enum.map(names, &to_string/1),
      else: raise(ArgumentError, error_message(names))
  end

  # Tells if an operation changes a small table, e.g. `alter table(:countries)` or
  # `create index(:countries, [:name])`
  def changed?(small_tables, {:alter, _, [{:table, _, [name | _]}, _]}),
    do: member?(small_tables, name)

  def changed?(small_tables, {_function, _, [{type, _, [name | _]} | _]})
      when type in [:constraint, :index, :unique_index],
      do: member?(small_tables, name)

  def changed?(_small_tables, _operation), do: false

  defp member?(small_tables, name), do: name?(name) and to_string(name) in small_tables

  defp name?(name), do: (is_atom(name) and name not in [nil, true, false]) or is_binary(name)

  defp error_message(value) do
    """
    invalid :small_tables in :excellent_migrations config: #{inspect(value)}

    Expected a list of names, e.g.

        config :excellent_migrations, small_tables: [:countries, :currencies]
    """
  end
end
