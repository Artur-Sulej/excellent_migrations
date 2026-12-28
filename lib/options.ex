defmodule ExcellentMigrations.Options do
  @moduledoc false

  # Reads options of a function from AST. Only a literal list can be read, or a literal part of
  # `[null: false] ++ opts`. Values from a variable, a module attribute or a function call are
  # treated as not given.
  def read(options) when is_list(options), do: options
  def read({:++, _, [left, right]}), do: read(left) ++ read(right)
  def read(_options), do: []

  def get(options, key), do: options |> read() |> Keyword.get(key)
end
