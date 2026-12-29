defmodule ExcellentMigrations.MessageGeneratorTest do
  use ExUnit.Case, async: true
  import ExUnit.CaptureIO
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

  test "builds a report with all dangers" do
    dangers =
      for line <- 1..600, do: %{type: :column_removed, path: "a#{rem(line, 3)}.exs", line: line}

    report = dangers |> MessageGenerator.build_report("warning") |> IO.iodata_to_binary()

    assert String.starts_with?(report, "[warning] Column removed in a1.exs:1\n  https://")
    assert 600 == report |> String.split("[warning] ") |> tl() |> length()
    assert String.ends_with?(report, "\n\nPotentially dangerous operations: 600, files: 3")
  end

  test "prints all dangers" do
    dangers = for line <- 1..600, do: %{type: :column_removed, path: "a.exs", line: line}
    output = capture_io(fn -> MessageGenerator.print_report(dangers, "error") end)
    assert 600 == output |> String.split("[error] ") |> tl() |> length()
  end

  test "links lead to existing README sections" do
    for type <- danger_types() do
      message = MessageGenerator.build_message(%{type: type, path: "migration.exs", line: 1})
      [_, anchor] = String.split(message, "README.md#")

      assert anchor in readme_anchors(), "#{type} links to a missing section ##{anchor}"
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
