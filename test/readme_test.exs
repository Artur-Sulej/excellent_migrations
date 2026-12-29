defmodule ExcellentMigrations.ReadmeTest do
  use ExUnit.Case, async: true
  alias ExcellentMigrations.{DangerExplanations, DangersDetector}

  @config [
    enable_checks: [
      :config_comment_unused,
      :index_dropped,
      :migration_not_reversible,
      :string_column_added
    ]
  ]
  @old_database [engine: :postgres, version: 10]
  @new_database [engine: :postgres, version: 18]

  # They can't be avoided, so they need a config comment
  @unavoidable [:column_removed, :column_type_changed, :index_dropped, :raw_sql_executed]

  test "the danger that a section is about is detected in its BAD example" do
    examples = examples("BAD ❌")
    assert length(examples) > 15

    for {section, code} <- examples do
      sections = code |> detect_dangers(@old_database) |> Enum.map(&linked_section/1)
      assert section in sections, "#{section}\n#{code}"
    end
  end

  test "avoidable dangers are not detected in GOOD examples" do
    examples = examples("GOOD ✅")
    assert length(examples) > 15

    for {section, code} <- examples do
      # Other sections use defaults that are safe in newer databases
      database =
        if section == "adding-a-column-with-a-default-value",
          do: @old_database,
          else: @new_database

      dangers =
        detect_dangers(code, database) -- [:migration_not_reversible, :string_column_added]

      assert [] == dangers -- @unavoidable, code
    end
  end

  test "examples in usage-rules.md are safe and are shipped in the package" do
    rules = File.read!("usage-rules.md")
    examples = Regex.scan(~r/```elixir\n(.*?)```/s, rules, capture: :all_but_first)
    assert length(examples) == 2
    for [code] <- examples, do: assert([] == detect_dangers(code, @new_database), code)

    assert "usage-rules.md" in Mix.Project.config()[:package][:files]
  end

  # Returns anchors of sections and Elixir code from their parts that start with the header
  defp examples(header) do
    [_, checks] = "README.md" |> File.read!() |> String.split("\n## Checks\n")

    for section <- Regex.split(~r/(?=^\#{2,3} )/m, checks),
        [title | _] = String.split(section, "\n"),
        part <- Regex.split(~r/(?=\*\*(?:BAD|GOOD) )/, section),
        String.starts_with?(part, "**#{header}"),
        [code] <- Regex.scan(~r/```elixir\n(.*?)```/s, part, capture: :all_but_first),
        do: {anchor(title), code}
  end

  # The same way as GitHub does it
  defp anchor(title) do
    title
    |> String.trim_leading("#")
    |> String.trim()
    |> String.downcase()
    |> String.replace(~r/[^\w\- ]/, "")
    |> String.replace(" ", "-")
  end

  defp linked_section(type) do
    DangerExplanations.fetch!(type).section
  end

  defp detect_dangers(code, database) do
    code
    |> Code.string_to_quoted!()
    |> DangersDetector.detect_dangers(code, [{:database, database} | @config])
    |> Keyword.keys()
    |> Enum.uniq()
  end
end
