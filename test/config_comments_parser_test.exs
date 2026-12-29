defmodule ExcellentMigrations.ConfigCommentsParserTest do
  use ExUnit.Case
  import ExUnit.CaptureIO
  alias ExcellentMigrations.{ConfigCommentsParser, DangerExplanations}

  test "finds lines with config comment disable-for-file" do
    source_code =
      File.read!("test/example_migrations/20191026103009_safety_assured_with_config_comments.exs")

    assert [raw_sql_executed: {:all, 3}] == ConfigCommentsParser.parse(source_code)
  end

  test "finds lines with config comment disable-for-next-line" do
    source_code =
      "    # excellent_migrations:safety-assured-for-next-line raw_sql_executed column_renamed"

    assert [raw_sql_executed: 1, column_renamed: 1] == ConfigCommentsParser.parse(source_code)
  end

  test "ignores unknown config comments and prints a warning" do
    source_code = "# excellent_migrations:safety-assured raw_sql_executed"

    assert capture_io(:stderr, fn -> assert [] == ConfigCommentsParser.parse(source_code) end) =~
             "Unknown config comment in line 1: safety-assured raw_sql_executed"
  end

  test "prints a warning about unknown types" do
    for scope <- ["for-this-file", "for-next-line"] do
      source_code =
        "\n# excellent_migrations:safety-assured-#{scope} index_not_concurently, column_removed all"

      assert capture_io(:stderr, fn -> ConfigCommentsParser.parse(source_code, "priv/a.exs") end) =~
               "Unknown type in config comment in priv/a.exs:2: index_not_concurently, all. Did you mean index_not_concurrently?\n"

      assert capture_io(:stderr, fn -> ConfigCommentsParser.parse(source_code) end) =~
               "Unknown type in config comment in line 2: index_not_concurently, all. Did you mean index_not_concurrently?\n"
    end
  end

  # An atom can't be longer than 255 characters
  test "doesn't crash on a very long word" do
    link = "https://example.com/" <> String.duplicate("a", 300)
    source_code = "# excellent_migrations:safety-assured-for-this-file raw_sql_executed #{link}"

    output =
      capture_io(:stderr, fn ->
        assert {:raw_sql_executed, {:all, 1}} in ConfigCommentsParser.parse(source_code)
      end)

    assert output =~ "in line 1: #{link}\n"
  end

  test "suggests a similar type" do
    for {type, suggestion} <- [
          {"column-remved", "column-remved. Did you mean column_removed?"},
          {"remove_column", "remove_column. Did you mean column_removed?"},
          {"RAW_SQL_EXECUTED", "RAW_SQL_EXECUTED. Did you mean raw_sql_executed?"},
          {"all", "all"},
          {"table_removed", "table_removed"}
        ] do
      source_code = "# excellent_migrations:safety-assured-for-this-file #{type}"
      output = capture_io(:stderr, fn -> ConfigCommentsParser.parse(source_code) end)
      assert output == "[warning] Unknown type in config comment in line 1: #{suggestion}\n"
    end
  end

  test "suggests the right type if any letter is missing" do
    for type <- DangerExplanations.types(),
        name = Atom.to_string(type),
        i <- 1..String.length(name) do
      typo = name |> String.graphemes() |> List.delete_at(i - 1) |> Enum.join()
      source_code = "# excellent_migrations:safety-assured-for-this-file #{typo}"
      output = capture_io(:stderr, fn -> ConfigCommentsParser.parse(source_code) end)
      assert output =~ "#{typo}. Did you mean #{name}?"
    end
  end

  test "prints unknown words the way they are written" do
    source_code =
      "# excellent_migrations:safety-assured-for-this-file raw-sql-executed - small-table"

    assert capture_io(:stderr, fn -> ConfigCommentsParser.parse(source_code) end) =~
             "in line 1: -, small-table\n"
  end

  test "doesn't print a warning about any of known types" do
    for type <- DangerExplanations.types() do
      name = Atom.to_string(type)
      types = "#{name} #{String.replace(name, "_", "-")}"
      source_code = "# excellent_migrations:safety-assured-for-this-file #{types}"

      output =
        capture_io(:stderr, fn ->
          assert [{type, {:all, 1}}, {type, {:all, 1}}] == ConfigCommentsParser.parse(source_code)
        end)

      assert output == ""
    end
  end

  test "ignores comments that only mention the library" do
    source_code = "# excellent_migrations is a library\n# see excellent_migrations README"

    assert capture_io(:stderr, fn -> assert [] == ConfigCommentsParser.parse(source_code) end) ==
             ""
  end

  test "works for a comment after code" do
    source_code =
      ~s|execute("X") # excellent_migrations:safety-assured-for-this-file raw_sql_executed|

    assert [raw_sql_executed: {:all, 1}] == ConfigCommentsParser.parse(source_code)
  end

  test "works for types separated with commas, many spaces and tabs" do
    source_code =
      "# excellent_migrations: safety-assured-for-next-line  raw_sql_executed,column_renamed,\tnot_null_added\r\n"

    assert [raw_sql_executed: 1, column_renamed: 1, not_null_added: 1] ==
             ConfigCommentsParser.parse(source_code)
  end

  test "works for kebab case" do
    source_code =
      "    # excellent_migrations:safety-assured-for-next-line raw-sql-executed column_renamed"

    assert [raw_sql_executed: 1, column_renamed: 1] == ConfigCommentsParser.parse(source_code)
  end
end
