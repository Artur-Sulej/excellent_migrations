defmodule ExcellentMigrations.ValidationParserTest do
  use ExUnit.Case, async: true
  alias ExcellentMigrations.ValidationParser

  @constraint ~s|create constraint(:recipes, :positive, check: "size > 0", validate: false)|
  @validation ~s|execute "ALTER TABLE recipes VALIDATE CONSTRAINT positive", ""|

  test "detects a constraint validated in the same migration" do
    for added <- [
          @constraint,
          "alter table(:recipes), do: add(:author_id, references(:authors, validate: false))",
          "alter table(:recipes), do: add(:size, :integer)",
          "drop constraint(:recipes, :old)",
          "alter table(:recipes), do: modify(:a, references(:b, validate: false), from: :id)",
          ~s|execute "ALTER TABLE recipes ADD CONSTRAINT positive CHECK (size > 0) NOT VALID", ""|,
          ~s|repo().query!("ALTER TABLE recipes ADD CHECK (size > 0) not valid")|
        ],
        validated <- [
          @validation,
          ~S|execute("alter table #{table} validate constraint #{name}")|,
          ~s|repo().query!("ALTER TABLE recipes VALIDATE CONSTRAINT positive")|,
          ~s|Ecto.Adapters.SQL.query!(repo(), "ALTER TABLE a VALIDATE CONSTRAINT b", [])|
        ] do
      assert [constraint_validated_in_same_migration: 2] == parse("#{added}\n#{validated}")
    end
  end

  test "detects both operations in one SQL" do
    assert [constraint_validated_in_same_migration: 1] ==
             parse("""
             execute \"\"\"
             ALTER TABLE recipes ADD CONSTRAINT positive CHECK (size > 0) NOT VALID;
             ALTER TABLE recipes VALIDATE CONSTRAINT positive;
             \"\"\"
             """)
  end

  test "detects each validation" do
    assert [
             constraint_validated_in_same_migration: 4,
             constraint_validated_in_same_migration: 5
           ] ==
             parse("""
             def up do
               #{@validation}
               #{@constraint}
               #{@validation}
               #{@validation}
             end
             """)
  end

  test "does not detect a constraint that is not validated under a lock" do
    for code <- [
          @constraint,
          @validation,
          # The validation takes only a light lock, and the strong one comes after it
          "#{@validation}\n#{@constraint}",
          "@disable_ddl_transaction true\n#{@constraint}\n#{@validation}",
          "def up do\n#{@constraint}\nend\ndef down do\n#{@validation}\nend",
          "#{@constraint}\nexecute sql"
        ] do
      assert [] == parse(code), code
    end
  end

  defp parse(code), do: code |> Code.string_to_quoted!() |> ValidationParser.parse()
end
