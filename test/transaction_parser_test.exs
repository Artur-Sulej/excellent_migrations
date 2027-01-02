defmodule ExcellentMigrations.TransactionParserTest do
  use ExUnit.Case, async: true
  alias ExcellentMigrations.TransactionParser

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

  test "detects data read after a table is changed" do
    for changed <- [
          "alter table(:recipes), do: add(:size, :integer)",
          @constraint,
          ~s|execute "ALTER TABLE recipes ADD CHECK (size > 0) NOT VALID"|
        ],
        read <- [
          "repo().all(query)",
          "Cookbook.Repo.all(query)",
          "repo().stream(query)",
          "repo().aggregate(Recipe, :count)",
          "for(recipe <- repo().all(Recipe), do: change(recipe))",
          ~s|repo().query!("SELECT id FROM recipes")|,
          ~s|Ecto.Adapters.SQL.query!(repo(), "select id from recipes", [])|,
          ~s|execute("\\n  SELECT id FROM recipes")|
        ] do
      code = "#{changed}\nflush()\n#{read}"
      assert [query_while_table_locked: 3] == parse(code), code

      helper = "def up do\n#{changed}\nbackfill()\nend\ndefp backfill do\n#{read}\nend"
      assert [{:query_while_table_locked, line}] = parse(helper), helper
      assert line in 6..8
    end
  end

  test "detects data read with a repo of any name" do
    for repo <- ["MyApp.ReadRepo", "@repo", "the_repo"] do
      code = "alter table(:recipes), do: add(:size, :integer)\n#{repo}.all(query)"
      assert [query_while_table_locked: 2] == parse(code), repo
    end
  end

  test "does not detect data read without a lock" do
    change = "alter table(:recipes), do: add(:size, :integer)"

    for code <- [
          "repo().all(query)",
          "repo().all(query)\n#{change}",
          "create table(:recipes)\nflush()\nrepo().all(query)",
          "@disable_ddl_transaction true\n#{change}\nflush()\nrepo().all(query)",
          "defp read, do: repo().all(query)\ndef up do\nread()\n#{change}\nend",
          "#{change}\nEnum.all?(list)",
          "#{change}\nRecipes.all()",
          "#{change}\nrepo().get!(Recipe, 1)",
          ~s|#{change}\nexecute "COMMENT ON TABLE recipes IS 'SELECT'"|
        ] do
      assert [] == parse(code), code
    end
  end

  test "does not detect operations after the transaction, because nothing is locked anymore" do
    after_transaction = fn head ->
      """
      def change do
        #{@constraint}
      end

      def #{head} do
        repo.query!("ALTER TABLE recipes VALIDATE CONSTRAINT positive")
        repo.all("recipes")
      end
      """
    end

    for head <- ["after_transaction(repo)", "after_transaction(repo) when repo == MyApp.Repo"],
        do: assert([] == parse(after_transaction.(head)), head)

    # It has its own transaction
    code = after_transaction.("after_transaction(repo)")
    code = String.replace(code, "repo.all", "repo.transaction(fun)\n    repo.all")
    assert [constraint_validated_in_same_migration: 6, query_while_table_locked: 8] == parse(code)

    # It's still in the transaction
    for head <- ["before_commit", "before_commit()", "helper(repo)"] do
      assert [constraint_validated_in_same_migration: 6, query_while_table_locked: 7] ==
               parse(after_transaction.(head)),
             head
    end
  end

  test "does not detect a constraint that is not validated under a lock" do
    for code <- [
          @constraint,
          @validation,
          # The validation takes only a light lock, and the strong one comes after it
          "#{@validation}\n#{@constraint}",
          "@disable_ddl_transaction true\n#{@constraint}\n#{@validation}",
          "#{@constraint}\nexecute sql"
        ] do
      assert [] == parse(code), code
    end
  end

  defp parse(code), do: code |> Code.string_to_quoted!() |> TransactionParser.parse()
end
