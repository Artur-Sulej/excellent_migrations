defmodule ExcellentMigrations.MessageGeneratorTest do
  use ExUnit.Case, async: true
  alias ExcellentMigrations.MessageGenerator

  @readme File.read!("README.md")
  @version Mix.Project.config()[:version]

  test "builds message with a link to README of the used version" do
    assert MessageGenerator.build_message(%{
             type: :column_renamed,
             path: "priv/repo/migrations/20191026103002_rename_column.exs",
             line: 4
           }) == """
           Column renamed in priv/repo/migrations/20191026103002_rename_column.exs:4
             https://github.com/Artur-Sulej/excellent_migrations/blob/v#{@version}/README.md#renaming-a-column\
           """
  end

  test "links lead to existing README sections" do
    for type <- danger_types() do
      message = MessageGenerator.build_message(%{type: type, path: "migration.exs", line: 1})
      [_, anchor] = String.split(message, "README.md#")

      assert anchor in readme_anchors(), "#{type} links to a missing section ##{anchor}"
      assert type == :table_dropped or anchor != "checks", "#{type} has no section assigned"
    end
  end

  defp danger_types do
    [_, list] = String.split(@readme, "Possible operation types are:\n\n")

    ~r/^\* `(\w+)`$/m
    |> Regex.scan(list, capture: :all_but_first)
    |> Enum.map(fn [type] -> String.to_atom(type) end)
  end

  # The same way as GitHub does it
  defp readme_anchors do
    ~r/^\#{2,3} (.+)$/m
    |> Regex.scan(@readme, capture: :all_but_first)
    |> Enum.map(fn [heading] ->
      heading
      |> String.downcase()
      |> String.replace(~r/[^\w\- ]/, "")
      |> String.replace(" ", "-")
    end)
  end
end
