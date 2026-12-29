defmodule ExcellentMigrations.ReadmeTest do
  use ExUnit.Case, async: true
  alias ExcellentMigrations.DangersDetector

  @config [
    database: [engine: :postgres, version: 10],
    enable_checks: [:index_dropped, :migration_not_reversible, :string_column_added]
  ]

  # They can't be avoided, so they need a config comment
  @unavoidable [:column_removed, :column_type_changed, :index_dropped, :raw_sql_executed]

  test "dangers are detected in all BAD examples" do
    examples = examples("BAD ❌")
    assert length(examples) > 15
    for code <- examples, do: assert([_ | _] = detect_dangers(code), code)
  end

  test "avoidable dangers are not detected in GOOD examples" do
    examples = examples("GOOD ✅")
    assert length(examples) > 15

    for code <- examples do
      dangers = detect_dangers(code) -- [:migration_not_reversible, :string_column_added]
      assert [] == dangers -- @unavoidable, code
    end
  end

  # Returns Elixir code from parts of README that start with the header
  defp examples(header) do
    [_, checks] = "README.md" |> File.read!() |> String.split("\n## Checks\n")

    for part <- Regex.split(~r/(?=\*\*(?:BAD|GOOD) )|(?=^\#{2,3} )/m, checks),
        String.starts_with?(part, "**#{header}"),
        [code] <- Regex.scan(~r/```elixir\n(.*?)```/s, part, capture: :all_but_first),
        do: code
  end

  defp detect_dangers(code) do
    code
    |> Code.string_to_quoted!()
    |> DangersDetector.detect_dangers(code, @config)
    |> Keyword.keys()
    |> Enum.uniq()
  end
end
