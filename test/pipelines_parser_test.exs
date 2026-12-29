defmodule ExcellentMigrations.PipelinesParserTest do
  use ExUnit.Case, async: true
  alias ExcellentMigrations.PipelinesParser

  test "maps lines of calls to the first line of a pipeline" do
    source_code = """
    :recipes
    |> index([:name])
    |> create()

    :recipes |> table() |> drop()
    """

    assert %{2 => 1, 3 => 1, 5 => 5} == PipelinesParser.parse(source_code)
  end

  test "returns nothing for code that can't be parsed" do
    assert %{} == PipelinesParser.parse("def up do")
  end
end
