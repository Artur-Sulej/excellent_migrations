defmodule ExcellentMigrations.Options do
  @moduledoc false

  # Reads options of a function from AST. Only a literal list can be read, or a literal part of
  # `[null: false] ++ opts`, `[{:null, false} | opts]` and `Keyword.merge(opts, null: false)`.
  # Values from a variable, a module attribute or a function call are treated as not given.
  def read(options) when is_list(options) do
    Enum.flat_map(options, fn
      {:|, _, [head, tail]} -> [head | read(tail)]
      option -> [option]
    end)
  end

  def read({:++, _, [left, right]}), do: read(left) ++ read(right)

  # Values from the second list are more important
  def read({{:., _, [{:__aliases__, _, [:Keyword]}, :merge]}, _, [left, right]}),
    do: read(right) ++ read(left)

  def read(_options), do: []

  def get(options, key), do: options |> read() |> Keyword.get(key)
end
