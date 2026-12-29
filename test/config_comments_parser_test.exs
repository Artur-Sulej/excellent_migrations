defmodule ExcellentMigrations.ConfigCommentsParserTest do
  use ExUnit.Case
  import ExUnit.CaptureLog
  alias ExcellentMigrations.ConfigCommentsParser

  test "finds lines with config comment disable-for-file" do
    source_code =
      File.read!("test/example_migrations/20191026103009_safety_assured_with_config_comments.exs")

    assert [raw_sql_executed: :all] == ConfigCommentsParser.parse(source_code)
  end

  test "finds lines with config comment disable-for-next-line" do
    source_code =
      "    # excellent_migrations:safety-assured-for-next-line raw_sql_executed column_renamed"

    assert [raw_sql_executed: 1, column_renamed: 1] == ConfigCommentsParser.parse(source_code)
  end

  test "ignores unknown config comments and logs a warning" do
    source_code = "# excellent_migrations:safety-assured raw_sql_executed"

    assert capture_log(fn -> assert [] == ConfigCommentsParser.parse(source_code) end) =~
             "Unknown config comment in line 1: safety-assured raw_sql_executed"
  end

  test "ignores comments that only mention the library" do
    source_code = "# excellent_migrations is a library\n# see excellent_migrations README"
    assert capture_log(fn -> assert [] == ConfigCommentsParser.parse(source_code) end) == ""
  end

  test "works for a comment after code" do
    source_code =
      ~s|execute("X") # excellent_migrations:safety-assured-for-this-file raw_sql_executed|

    assert [raw_sql_executed: :all] == ConfigCommentsParser.parse(source_code)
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
