defmodule ExcellentMigrations.AstParserTest do
  use ExUnit.Case
  alias ExcellentMigrations.{AstParser, DatabaseConfig}

  test "detects table renamed" do
    ast =
      string_to_ast(~s"""
      rename table("recipes"), to: table("dish_algorithms")
      """)

    assert [table_renamed: 1] == AstParser.parse(ast)
  end

  test "detects column renamed" do
    ast = string_to_ast("rename table(:recipes), :filling, to: :stuffing")
    assert [column_renamed: 1] == AstParser.parse(ast)
  end

  test "detects column type changed" do
    ast1 = string_to_ast("modify(:size, :integer)")
    ast2 = string_to_ast("modify(:size, :integer, from: :string)")

    assert [column_type_changed: 1] == AstParser.parse(ast1)
    assert [column_type_changed: 1] == AstParser.parse(ast2)
  end

  test "does not detect column type changed if it stays the same" do
    for options <- [
          ":text, from: :text",
          ":text, null: true, from: {:text, null: false}",
          ":integer, default: 1, from: {:integer, default: nil}",
          ":string, size: 50, from: {:string, size: 50, null: false}",
          ":decimal, precision: 10, scale: 2, from: {:decimal, scale: 2, precision: 10}",
          "{:array, :text}, default: [], from: {:array, :text}",
          ":\"timestamp(3)\", from: :\"timestamp(3)\"",
          "@type, null: true, from: {@type, null: false}",
          "Ecto.Enum, comment: \"new\", from: {Ecto.Enum, comment: \"old\"}",
          "references(:a, validate: false), from: references(:b)",
          "references(:a, type: :uuid, validate: false), from: :uuid"
        ] do
      assert [] == parse_in_alter("modify :size, #{options}"), options
    end
  end

  test "detects column type changed if it is not the same" do
    for options <- [
          ":text",
          ":text, null: true",
          ":text, from: :string",
          ":bigint, null: true, from: {:integer, null: false}",
          ":string, size: 50, from: :string",
          ":string, size: 50, from: {:string, size: 100}",
          ":string, from: {:string, size: 100}",
          ":decimal, precision: 10, scale: 4, from: {:decimal, precision: 10, scale: 2}",
          ":text, collation: \"C\", from: :text",
          "{:array, :text}, from: {:array, :string}",
          ":text, from: type",
          "type, from: :text",
          ":text, from: nil",
          ":text, options",
          ":text, [from: :text] ++ options",
          ":text, [{:from, :text} | options]",
          ":text, Keyword.merge(options, from: :text)",
          ":text, [size(), from: :text]",
          ":text, from: {:text, [size()]}",
          "references(:a, [validate: false] ++ options), from: references(:b)",
          "references(:a, validate: false), from: :bigint",
          "references(:a, type: :uuid, validate: false), from: references(:b)"
        ] do
      assert [column_type_changed: 2] == parse_in_alter("modify :size, #{options}"), options
    end
  end

  test "detects not null constraint added to column" do
    ast = string_to_ast("modify :cookbook_id, :integer, null: false")
    assert [column_type_changed: 1, not_null_added: 1] == AstParser.parse(ast)
  end

  test "detects json column added" do
    ast1 = string_to_ast(~s(add :details, :json, null: false, default: "{}"))
    ast2 = string_to_ast(~s(add :details, :jsonb, null: false, default: "{}"))
    assert [json_column_added: 1] == AstParser.parse(ast1)
    assert [] == AstParser.parse(ast2)
  end

  test "detects json column added using if not exists" do
    ast1 = string_to_ast(~s(add_if_not_exists :details, :json, null: false, default: "{}"))
    ast2 = string_to_ast(~s(add_if_not_exists :details, :jsonb, null: false, default: "{}"))
    assert [json_column_added: 1] == AstParser.parse(ast1)
    assert [] == AstParser.parse(ast2)
  end

  test "detects reference added on column modify without [validate: false] option" do
    ast1 =
      string_to_ast("""
      alter table(:recipes) do
        modify :ingredient_id, references(:ingredients)
      end
      """)

    ast2 =
      string_to_ast("modify(:ingredient_id, references(:ingredients), from: references(:stuff))")

    ast3 =
      string_to_ast("modify(:ingredient_id, references(:ingredients), null: true)")

    ast4 = string_to_ast("modify(:ingredient_id, references(:ingredients, validate: false))")

    ast5 =
      string_to_ast(
        "modify(:ingredient_id, references(:ingredients, validate: false), null: true)"
      )

    assert [column_type_changed: 2, column_reference_added: 2] == AstParser.parse(ast1)
    assert [column_reference_added: 1] == AstParser.parse(ast2)
    assert [column_type_changed: 1, column_reference_added: 1] == AstParser.parse(ast3)
    assert [column_type_changed: 1] == AstParser.parse(ast4)
    assert [column_type_changed: 1] == AstParser.parse(ast5)
  end

  test "detects reference added on column add without [validate: false] option" do
    ast1 =
      string_to_ast("""
      alter table(:recipes) do
        add :ingredient_id, references(:ingredients)
      end
      """)

    ast2 = string_to_ast("add :ingredient_id, references(:ingredients, on_delete: :delete_all)")

    ast3 =
      string_to_ast(
        "add :ingredient_id, references(:ingredients, on_delete: :delete_all), null: true"
      )

    ast4 = string_to_ast("add :ingredient_id, references(:ingredients, validate: true)")

    ast5 =
      string_to_ast("add :ingredient_id, references(:ingredients, validate: true), null: true")

    ast6 = string_to_ast("add :ingredient_id, references(:ingredients, validate: false)")

    ast7 =
      string_to_ast("add :ingredient_id, references(:ingredients, validate: false), null: true")

    assert [{:column_reference_added, 2}] == AstParser.parse(ast1)
    assert [{:column_reference_added, 1}] == AstParser.parse(ast2)
    assert [{:column_reference_added, 1}] == AstParser.parse(ast3)
    assert [{:column_reference_added, 1}] == AstParser.parse(ast4)
    assert [{:column_reference_added, 1}] == AstParser.parse(ast5)
    assert [] == AstParser.parse(ast6)
    assert [] == AstParser.parse(ast7)
  end

  test "detects reference added using if not exists" do
    ast =
      string_to_ast("""
      alter table(:recipes) do
        add_if_not_exists :ingredient_id, references(:ingredients)
        add_if_not_exists :ingredient_id, references(:ingredients), null: true
        add_if_not_exists :ingredient_id, references(:ingredients, on_delete: :delete_all)
        add_if_not_exists :ingredient_id, references(:ingredients, validate: true), null: true
        add_if_not_exists :ingredient_id, references(:ingredients, validate: false)
        add_if_not_exists :ingredient_id, references(:ingredients, validate: false), null: true
      end
      """)

    assert [
             column_reference_added: 2,
             column_reference_added: 3,
             column_reference_added: 4,
             column_reference_added: 5
           ] == AstParser.parse(ast)
  end

  test "detects all functions that change indexes not concurrently" do
    for function <- ~w(create create_if_not_exists drop drop_if_exists),
        index <- ~w(index unique_index) do
      ast = string_to_ast("#{function} #{index}(:recipes, [:cuisine])")
      assert {:index_not_concurrently, 1} in AstParser.parse(ast), "#{function} #{index}"
    end
  end

  test "detects index dropped not concurrently with a mode" do
    ast1 = string_to_ast("drop index(:recipes, [:cuisine]), mode: :cascade")
    ast2 = string_to_ast("drop index(:recipes, [:cuisine], concurrently: true), mode: :cascade")

    ast3 = string_to_ast("drop index(recipes_index)")

    assert [index_not_concurrently: 1, index_dropped: 1] == AstParser.parse(ast1)
    assert [index_dropped: 1] == AstParser.parse(ast2)
    assert [index_dropped: 1] == AstParser.parse(ast3)
  end

  test "detects many columns in index created if not exists" do
    ast = string_to_ast("create_if_not_exists index(:recipes, [:a, :b, :c, :d])")
    assert [index_not_concurrently: 1, many_columns_index: 1] == AstParser.parse(ast)
  end

  test "detects check constraint added" do
    ast =
      string_to_ast(~s"""
      create constraint("ingredients", :price_must_be_positive, check: "price > 0")
      """)

    assert [check_constraint_added: 1] == AstParser.parse(ast)
  end

  test "does not detect check constraint added with validate: false" do
    ast =
      string_to_ast(~s"""
      create constraint("ingredients", :price_must_be_positive, check: "price > 0", validate: false)
      """)

    assert [] == AstParser.parse(ast)
  end

  test "detects check constraint added with validate: true" do
    ast =
      string_to_ast(~s"""
      create constraint("ingredients", :price_must_be_positive, check: "price > 0", validate: true)
      """)

    assert [check_constraint_added: 1] == AstParser.parse(ast)
  end

  test "detects exclusion constraint added" do
    ast =
      string_to_ast(
        ~s|create constraint(:bookings, :no_overlap, exclude: "gist (during WITH &&)")|
      )

    assert [check_constraint_added: 1] == AstParser.parse(ast)
  end

  test "detects records modified" do
    ast1 =
      string_to_ast("""
      %Dumpling{}
        |> Ecto.Changeset.change(params)
        |> Repo.insert!()
      """)

    ast2 = string_to_ast("Repo.insert_all(Vegetables, vegs)")
    ast3 = string_to_ast("Restaurant.Repo.update_all(query, [])")

    ast4 =
      string_to_ast("""
      Kitchen.Repo.delete_all(
        from(m in Meat,
          where: m.id == ^id
        )
      )
      """)

    ast5 =
      string_to_ast("""
      stuff
        |> change()
        |> some_fun1(data[:some_key])
        |> some_fun2(this: data[:other_key])
        |> Repo.update!()
      """)

    ast6 = string_to_ast("Repo.insert_or_update!(changeset)")

    assert [operation_insert: 3] == AstParser.parse(ast1)
    assert [operation_insert: 1] == AstParser.parse(ast2)
    assert [operation_update: 1] == AstParser.parse(ast3)
    assert [operation_delete: 1] == AstParser.parse(ast4)
    assert [operation_update: 5] == AstParser.parse(ast5)
    assert [operation_insert: 1] == AstParser.parse(ast6)
  end

  test "does not flag functions of other modules" do
    for code <- [
          ":ets.insert(:cache, {1})",
          "Map.update!(map, :a, fun)",
          "__MODULE__.insert_all(rows)",
          "Keyword.delete(opts, :a)",
          "MapSet.delete(set, 1)",
          "Enum.map(rows, & &1.update)",
          "recipe.update",
          "recipe.update + recipe.query"
        ] do
      assert [] == code |> string_to_ast() |> AstParser.parse(), code
    end
  end

  test "recognizes a repo with any name" do
    for repo <- [
          "MyApp.ReadRepo",
          "ReadRepo",
          "the_repo",
          "@repo",
          "@read_repo",
          "my_repo()",
          "Application.get_env(:my_app, :repo)",
          "opts[:repo]",
          "opts.repo"
        ] do
      for {code, type} <- [
            {"delete_all(\"recipes\")", :operation_delete},
            {"insert!(recipe)", :operation_insert},
            {"update_all(\"recipes\", set: [a: 1])", :operation_update},
            {"query!(\"DELETE FROM recipes\")", :raw_sql_executed}
          ] do
        assert [{type, 1}] == "#{repo}.#{code}" |> string_to_ast() |> AstParser.parse(),
               "#{repo}.#{code}"
      end

      assert [] == "#{repo}.query!(\"SELECT 1\")" |> string_to_ast() |> AstParser.parse(), repo

      for {function, type} <- [insert!: :operation_insert, query!: :raw_sql_executed] do
        code = "Enum.each(rows, &#{repo}.#{function}/1)"
        assert [{type, 1}] == code |> string_to_ast() |> AstParser.parse(), code
      end
    end
  end

  test "detects renamed tables and columns if they are not given directly" do
    for {code, type} <- [
          {"rename my_table(), to: new_table()", :table_renamed},
          {"rename table(:recipes), to: new_table", :table_renamed},
          {"rename my_table(), :size, to: :weight", :column_renamed}
        ],
        do: assert([{type, 1}] == code |> string_to_ast() |> AstParser.parse(), code)

    for code <- [
          "rename my_index(), to: \"name\"",
          "rename index(:recipes, [:size]), to: new_name"
        ],
        do: assert([] == code |> string_to_ast() |> AstParser.parse(), code)
  end

  test "detects json in arrays and in modified columns" do
    for {code, types} <- [
          {"add :a, {:array, :json}", [:json_column_added]},
          {"modify :a, :json", [:column_type_changed, :json_column_added]},
          {"modify :a, :jsonb", [:column_type_changed]},
          {"modify :a, :json, null: true, from: {:json, null: false}", []}
        ] do
      ast = string_to_ast("alter table(:recipes) do\n#{code}\nend")
      assert types == ast |> AstParser.parse() |> Keyword.keys(), code
    end
  end

  test "treats any other module as a repo" do
    for {code, type} <- [
          {"DB.delete_all(\"recipes\")", :operation_delete},
          {"MyApp.Repository.insert_all(\"recipes\", rows)", :operation_insert},
          {"R.update_all(\"recipes\", set: [a: 1])", :operation_update},
          {"Ecto.Multi.update_all(multi, :a, \"recipes\", set: [a: 1])", :operation_update},
          {"DB.insert!(recipe)", :operation_insert},
          {"Recipes.update(recipe, size: 1)", :operation_update},
          {"DB.query!(\"DELETE FROM recipes\")", :raw_sql_executed},
          {"Postgrex.query!(conn, \"DELETE FROM recipes\", [])", :raw_sql_executed},
          {"Enum.each(queries, &DB.query!/1)", :raw_sql_executed}
        ],
        do: assert([{type, 1}] == code |> string_to_ast() |> AstParser.parse(), code)

    for code <- [
          "DB.query!(\"SELECT 1\")",
          "Postgrex.query!(conn, \"SELECT 1\", [])",
          "DB.all(\"recipes\")"
        ],
        do: assert([] == code |> string_to_ast() |> AstParser.parse(), code)
  end

  test "reports a captured function once" do
    for module <- ["repo()", "@repo", "the_repo", "MyApp.ReadRepo", "Ecto.Adapters.SQL"] do
      code = "Enum.each(queries, &#{module}.query!/2)"
      assert [raw_sql_executed: 1] == code |> string_to_ast() |> AstParser.parse(), code
    end
  end

  test "checks functions that Ecto 3.15 runs before and after the transaction" do
    ast =
      string_to_ast("""
      def before_transaction(the_repo), do: the_repo.query!("DELETE FROM recipes")

      def after_transaction(the_repo) do
        the_repo.update_all("recipes", set: [a: 1])
      end
      """)

    assert [raw_sql_executed: 1, operation_update: 4] == AstParser.parse(ast)
  end

  test "does not flag read-only Repo operations" do
    ast1 = string_to_ast("Repo.one(query)")
    ast2 = string_to_ast("Repo.one!(query)")
    ast3 = string_to_ast("Repo.all(query)")
    ast4 = string_to_ast("Repo.get(User, id)")
    ast5 = string_to_ast("Repo.get!(User, id)")
    ast6 = string_to_ast("Repo.get_by(User, email: email)")
    ast7 = string_to_ast(~s|Repo.query("SELECT 1")|)
    ast8 = string_to_ast(~s|Repo.query!("SELECT 1")|)
    ast9 = string_to_ast("Repo.aggregate(query, :count)")
    ast10 = string_to_ast("Repo.exists?(query)")

    assert [] == AstParser.parse(ast1)
    assert [] == AstParser.parse(ast2)
    assert [] == AstParser.parse(ast3)
    assert [] == AstParser.parse(ast4)
    assert [] == AstParser.parse(ast5)
    assert [] == AstParser.parse(ast6)
    assert [] == AstParser.parse(ast7)
    assert [] == AstParser.parse(ast8)
    assert [] == AstParser.parse(ast9)
    assert [] == AstParser.parse(ast10)
  end

  test "detects raw SQL executed" do
    ast1 =
      string_to_ast("""
      def up do
        execute("CREATE INDEX idx_recipes_geog ON recipes using GIST(Geography(geom));")
      end

      def down do
        execute("DROP INDEX idx_recipes_geog;")
      end
      """)

    ast2 = string_to_ast(~s(execute "SQL up", "SQL down"))
    assert [raw_sql_executed: 2, raw_sql_executed: 6] == AstParser.parse(ast1)
    assert [raw_sql_executed: 1] == AstParser.parse(ast2)
  end

  test "detects index added not concurrently" do
    ast_single = string_to_ast("create index(:recipes, :cuisine)")
    ast_single_with_opts = string_to_ast("create index(:recipes, :cuisine, unique: true)")
    ast_multi = string_to_ast("create index(:recipes, [:cuisine])")
    ast_multi_with_opts = string_to_ast("create index(:recipes, [:cuisine], unique: true)")
    ast_conc_false = string_to_ast("create index(:recipes, [:cuisine], concurrently: false)")
    ast_conc_true = string_to_ast("create index(:recipes, [:cuisine], concurrently: true)")

    assert [index_not_concurrently: 1] == AstParser.parse(ast_single)
    assert [index_not_concurrently: 1] == AstParser.parse(ast_single_with_opts)
    assert [index_not_concurrently: 1] == AstParser.parse(ast_multi)
    assert [index_not_concurrently: 1] == AstParser.parse(ast_multi_with_opts)
    assert [index_not_concurrently: 1] == AstParser.parse(ast_conc_false)
    assert [] == AstParser.parse(ast_conc_true)
  end

  test "detects index added not concurrently using if not exists" do
    ast_single = string_to_ast("create_if_not_exists index(:recipes, :cuisine)")

    ast_single_with_opts =
      string_to_ast("create_if_not_exists index(:recipes, :cuisine, unique: true)")

    ast_multi = string_to_ast("create_if_not_exists index(:recipes, [:cuisine])")

    ast_multi_with_opts =
      string_to_ast("create_if_not_exists index(:recipes, [:cuisine], unique: true)")

    ast_conc_false =
      string_to_ast("create_if_not_exists index(:recipes, [:cuisine], concurrently: false)")

    ast_conc_true =
      string_to_ast("create_if_not_exists index(:recipes, [:cuisine], concurrently: true)")

    assert [index_not_concurrently: 1] == AstParser.parse(ast_single)
    assert [index_not_concurrently: 1] == AstParser.parse(ast_single_with_opts)
    assert [index_not_concurrently: 1] == AstParser.parse(ast_multi)
    assert [index_not_concurrently: 1] == AstParser.parse(ast_multi_with_opts)
    assert [index_not_concurrently: 1] == AstParser.parse(ast_conc_false)
    assert [] == AstParser.parse(ast_conc_true)
  end

  test "detects unique index added not concurrently" do
    ast_single = string_to_ast("create unique_index(:recipes, :cuisine)")
    ast_single_with_opts = string_to_ast("create unique_index(:recipes, :cuisine, unique: true)")
    ast_multi = string_to_ast("create unique_index(:recipes, [:cuisine])")
    ast_multi_with_opts = string_to_ast("create unique_index(:recipes, [:cuisine], unique: true)")

    ast_conc_false =
      string_to_ast("create unique_index(:recipes, [:cuisine], concurrently: false)")

    ast_conc_true = string_to_ast("create unique_index(:recipes, [:cuisine], concurrently: true)")

    assert [index_not_concurrently: 1] == AstParser.parse(ast_single)
    assert [index_not_concurrently: 1] == AstParser.parse(ast_single_with_opts)
    assert [index_not_concurrently: 1] == AstParser.parse(ast_multi)
    assert [index_not_concurrently: 1] == AstParser.parse(ast_multi_with_opts)
    assert [index_not_concurrently: 1] == AstParser.parse(ast_conc_false)
    assert [] == AstParser.parse(ast_conc_true)
  end

  test "detects unique index added not concurrently using if not exists" do
    ast_single = string_to_ast("create_if_not_exists unique_index(:recipes, :cuisine)")

    ast_single_with_opts =
      string_to_ast("create_if_not_exists unique_index(:recipes, :cuisine, unique: true)")

    ast_multi = string_to_ast("create_if_not_exists unique_index(:recipes, [:cuisine])")

    ast_multi_with_opts =
      string_to_ast("create_if_not_exists unique_index(:recipes, [:cuisine], unique: true)")

    ast_conc_false =
      string_to_ast(
        "create_if_not_exists unique_index(:recipes, [:cuisine], concurrently: false)"
      )

    ast_conc_true =
      string_to_ast("create_if_not_exists unique_index(:recipes, [:cuisine], concurrently: true)")

    assert [index_not_concurrently: 1] == AstParser.parse(ast_single)
    assert [index_not_concurrently: 1] == AstParser.parse(ast_single_with_opts)
    assert [index_not_concurrently: 1] == AstParser.parse(ast_multi)
    assert [index_not_concurrently: 1] == AstParser.parse(ast_multi_with_opts)
    assert [index_not_concurrently: 1] == AstParser.parse(ast_conc_false)
    assert [] == AstParser.parse(ast_conc_true)
  end

  test "detects index with too many columns" do
    ast_too_many_not_concurrently =
      string_to_ast("create index(\"ingredients\", [:a, :b, :c, :d])")

    ast_many_columns =
      string_to_ast("create index(:ingredients, [:a, :b, :c, :d], concurrently: true)")

    ast_many_but_unique =
      string_to_ast(
        "create index(\"ingredients\", [:a, :b, :c, :d], concurrently: true, unique: true)"
      )

    ast_ok = string_to_ast("create index(\"ingredients\", [:a, :b, :c], concurrently: true)")

    ast_single_with_opts =
      string_to_ast("create index(\"ingredients\", :one_column, concurrently: true)")

    assert [index_not_concurrently: 1, many_columns_index: 1] ==
             AstParser.parse(ast_too_many_not_concurrently)

    assert [many_columns_index: 1] == AstParser.parse(ast_many_columns)
    assert [] == AstParser.parse(ast_many_but_unique)
    assert [] == AstParser.parse(ast_ok)
    assert [] == AstParser.parse(ast_single_with_opts)
  end

  test "detects column added with default" do
    alter_table =
      string_to_ast("""
      alter table("recipes") do
        add(:taste, :text, default: "sweet")
      end
      """)

    create_table =
      string_to_ast("""
      create table("recipes") do
        add(:taste, :text, default: "sweet")
      end
      """)

    assert [column_added_with_default: 2] == AstParser.parse(alter_table)
    assert [] == AstParser.parse(create_table)
  end

  test "does not detect volatile default when modifying a column" do
    ast =
      string_to_ast("""
      alter table("recipes") do
        modify(:boiling_minutes, :integer, default: fragment("random()"))
        modify(:cooling_minutes, :integer, null: false, default: fragment("random()"))
      end
      """)

    assert [column_type_changed: 2, column_type_changed: 3, not_null_added: 3] ==
             AstParser.parse(ast)
  end

  test "detects column added with volatile default" do
    ast_add_column1 =
      string_to_ast("""
      alter table("recipes") do
        add_if_not_exists(:identifier, :uuid, default: fragment("uuid_generate_v4()"))
      end
      """)

    ast_add_column2 =
      string_to_ast("""
      alter table("recipes") do
        add(:timestamp, :utc_datetime, default: fragment("clock_timestamp()"))
      end
      """)

    ast_create_empty_table =
      string_to_ast("""
      create table("recipes") do
        add(:timestamp, :utc_datetime, default: fragment("clock_timestamp()"))
      end
      """)

    ast_multiple_columns =
      string_to_ast("""
      alter table("recipes") do
        add(:name, :text)
        add(:identifier, :uuid, null: false, default: fragment("random()"))
      end
      """)

    assert [column_added_with_default: 2, column_volatile_default: 2] ==
             AstParser.parse(ast_add_column1)

    assert [column_added_with_default: 2, column_volatile_default: 2] ==
             AstParser.parse(ast_add_column2)

    assert [] == AstParser.parse(ast_create_empty_table)

    assert [column_added_with_default: 3, column_volatile_default: 3] ==
             AstParser.parse(ast_multiple_columns)
  end

  test "does not detect volatile default if it is the same for all rows" do
    for sql <- [
          ~S|"now()"|,
          ~S|"NOW ( )"|,
          ~S|"CURRENT_TIMESTAMP"|,
          ~S|"CURRENT_TIMESTAMP(0)"|,
          ~S|"(now() at time zone 'utc')"|,
          ~S|"timezone('utc', now())"|,
          ~S|"date_trunc('second', now()) + interval '1 day'"|,
          ~S|"'{}'::jsonb"|,
          ~S|"ARRAY[]::text[]"|,
          ~S|"'abc'::varchar(10)"|,
          ~S|"'random()'"|,
          ~S|"'it''s random()'"|,
          ~S|"'x'::character varying(10)"|,
          ~S|"CAST('1' AS numeric(10,2))"|,
          ~S|"pg_catalog.now()"|,
          ~S|"extract(epoch from now())::int"|,
          ~S|"jsonb_build_object('a', 1)"|,
          ~S|"(JSON_ARRAY())"|,
          ~S|"to_char(now(), 'YYYY')"|,
          ~S|"lower(trim(' A '))"|,
          ~S|~s(now(\))|,
          ~S|~S(now(\))|
        ] do
      assert [column_added_with_default: 2] == parse_column_with_default(sql), sql
    end
  end

  # The same functions are not volatile in `pg_proc` of Postgres 11-18
  @stable_defaults """
    abs(-1); age(now()); btrim('a'); cast('1' as int); ceil(1.5); ceiling(1.5); coalesce(null, 1);
    concat('a', 'b'); concat_ws(',', 'a'); current_time(0); current_timestamp(0); date('2026-01-01');
    date_part('day', now()); date_trunc('day', now()); decode('a', 'hex'); encode('a', 'hex');
    extract(epoch from now()); floor(1.5); format('a'); greatest(1, 2); initcap('a'); json_array();
    json_build_array(1); json_build_object('a', 1); json_object(); jsonb_build_array(1);
    jsonb_build_object('a', 1); least(1, 2); left('a', 1); length('a'); localtime(0);
    localtimestamp(0); lower('A'); lpad('a', 2); make_date(2026, 1, 1); make_interval(1); md5('a');
    now(); nullif(1, 2); repeat('a', 2); replace('a', 'b', 'c'); reverse('a'); right('a', 1);
    round(1.5); rpad('a', 2); sha256('a'); statement_timestamp(); string_to_array('a', ',');
    substring('a', 1); timezone('utc', now()); to_char(now(), 'YYYY'); to_date('2026', 'YYYY');
    to_json(1); to_jsonb(1); to_timestamp(0); transaction_timestamp(); trim('a'); trunc(1.5);
    upper('a'); '1'::bit(3); 'a'::char(3); 'a'::character(3); '1'::decimal(3, 1); '1'::float(3);
    '1'::interval(3); '1'::numeric(3, 1); '1'::time(3); '1'::timestamp(3); '1'::timestamptz(3);
    '1'::timetz(3); '1'::varbit(3); 'a'::varchar(3); 'a'::character varying(3)
  """

  test "does not detect volatile default in any of known stable functions and types" do
    defaults = String.split(@stable_defaults, ~r/;\s+/)
    assert length(defaults) == 73

    for sql <- defaults do
      assert [column_added_with_default: 2] == parse_column_with_default(inspect(sql)), sql
    end
  end

  test "detects volatile default given as a tuple" do
    ast =
      string_to_ast("""
      alter table(:recipes) do
        add :value1, :float, default: {:fragment, "random()"}
        add :value2, :float, default: {:fragment, sql}
        add :value3, :utc_datetime, default: {:fragment, "now()"}
      end
      """)

    assert [2, 3] == ast |> AstParser.parse() |> Keyword.get_values(:column_volatile_default)
  end

  test "detects defaults that can't be read" do
    for default <- [
          "@default",
          "fragment(@sql)",
          "{:fragment, sql}",
          ~S|defaults.get("size_#{unit}", [])|
        ] do
      ast =
        string_to_ast("""
        alter table(:recipes) do
          add :size, :integer, default: #{default}
        end
        """)

      assert 2 == ast |> AstParser.parse() |> Keyword.get(:column_added_with_unknown_default),
             default
    end
  end

  test "detects serial column added" do
    ast =
      string_to_ast("""
      alter table(:recipes) do
        add :number, :serial
        add :number2, :bigserial, null: false
        add_if_not_exists :number3, :smallserial
        add :number4, :integer
        add :number5, :serial8
        add :number6, :serial4
        add :number7, :serial2
      end
      """)

    ast_create_empty_table =
      string_to_ast("""
      create table(:recipes, primary_key: false) do
        add :id, :bigserial, primary_key: true
      end
      """)

    assert [
             column_volatile_default: 2,
             column_volatile_default: 3,
             column_volatile_default: 4,
             column_volatile_default: 6,
             column_volatile_default: 7,
             column_volatile_default: 8
           ] == AstParser.parse(ast)

    assert [] == AstParser.parse(ast_create_empty_table)
  end

  test "detects volatile default inside of other expressions" do
    for sql <- [
          ~S|"gen_random_uuid()"|,
          ~S|"public.uuid_generate_v4 ()"|,
          ~S|"now() + random() * interval '1 day'"|,
          ~S|"md5(random()::text)"|,
          ~S|"'a'::text \|\| clock_timestamp()"|,
          ~S|"nextval('recipes_seq')"|,
          ~S|"timezone('utc', now()::timetz)"|,
          ~S|"(CURRENT_TIME AT TIME ZONE 'utc')"|,
          ~S|"now()::time with time zone at time zone 'utc'"|,
          ~S|"now()::text -- it's\n \|\| random() -- it's"|,
          ~S|"random/**/()"|,
          ~S|"$$it's$$ \|\| random() \|\| $$it's$$"|,
          ~S|"losowość()"|,
          ~S|"gen$()"|,
          ~S|"random_string(10)"|,
          ~S|"E'it\\'s' \|\| random() \|\| 'x'"|,
          ~S|~s(random(\))|,
          ~S|"#{function}()"|,
          ~S|~s(#{sql})|,
          ~S|~S(random(\))|,
          ~S|sql|
        ] do
      assert [column_added_with_default: 2, column_volatile_default: 2] ==
               parse_column_with_default(sql),
             sql
    end
  end

  test "detects column added with default using if not exists" do
    ast =
      string_to_ast("""
      alter table("recipes") do
        add_if_not_exists(:taste, :text, default: "sweet")
      end
      """)

    assert [column_added_with_default: 2] == AstParser.parse(ast)
  end

  test "detects stored generated column added" do
    for generated <- [
          ~S|"ALWAYS AS (id::text) STORED"|,
          ~S|"always as (lower(name)) stored"|,
          ~S|~s(ALWAYS AS (data->>'name'\) STORED)|,
          ~S|"ALWAYS AS (#{expression}) STORED"|,
          ~S|"ALWAYS AS (lower(name)) #{kind}"|,
          ~S|"ALWAYS AS (lower(name))" <> " STORED"|,
          ~S|"(lower(name)) PERSISTENT"|,
          ~S|@generated|,
          ~S|if(pg?(), do: "ALWAYS AS (a) STORED", else: "(a) VIRTUAL")|
        ] do
      ast =
        string_to_ast("""
        alter table("recipes") do
          add :size, :integer
          add :generated, :text, null: false, generated: #{generated}
          add_if_not_exists :generated2, :text, generated: #{generated}
        end
        """)

      assert [generated_column_added: 3, generated_column_added: 4] == AstParser.parse(ast)
    end
  end

  test "detects identity column added" do
    ast =
      string_to_ast("""
      alter table("recipes") do
        add :number, :integer, generated: "BY DEFAULT AS IDENTITY"
        add :number2, :integer, generated: "ALWAYS AS IDENTITY (START 10)"
        add :number3, :identity
        add :number4, :identity, start_value: 100
      end
      """)

    assert [
             generated_column_added: 2,
             generated_column_added: 3,
             generated_column_added: 4,
             generated_column_added: 5
           ] == AstParser.parse(ast)
  end

  test "does not detect safe generated columns" do
    ast_virtual =
      string_to_ast("""
      alter table("recipes") do
        add :generated, :date, generated: "ALWAYS AS (date(stored_at)) VIRTUAL"
        add :generated2, :text, generated: "ALWAYS AS (CAST(id AS char))"
        add :generated3, :text, generated: "(\#{expression}) VIRTUAL"
        add :generated4, :text, generated: ~s|ALWAYS AS (stored) VIRTUAL|
        add :generated5, :text, generated: ~S|ALWAYS AS (stored) VIRTUAL|
      end
      """)

    ast_create_empty_table =
      string_to_ast("""
      create table("recipes") do
        add :number, :identity
        add :generated, :text, generated: "ALWAYS AS (id::text) STORED"
      end
      """)

    assert [] == AstParser.parse(ast_virtual)
    assert [] == AstParser.parse(ast_create_empty_table)
  end

  test "detects raw SQL executed from a file" do
    assert [raw_sql_executed: 1] == AstParser.parse(string_to_ast(~s|execute_file("up.sql")|))
    ast = string_to_ast("Enum.each(files, &execute_file/1)")
    assert [raw_sql_executed: 1] == AstParser.parse(ast)
    ast = string_to_ast("Enum.each(files, &execute_file()/1)")
    assert [raw_sql_executed: 1] == AstParser.parse(ast)
  end

  test "detects all operations that modify records" do
    for {type, operations} <- [
          operation_insert: ~w(insert insert! insert_all insert_or_update insert_or_update!),
          operation_update: ~w(update update! update_all),
          operation_delete: ~w(delete delete! delete_all)
        ],
        operation <- operations do
      ast = string_to_ast("Cookbook.Repo.#{operation}(recipe)")
      assert [{type, 1}] == AstParser.parse(ast), operation
    end
  end

  test "detects records modified with function repo" do
    ast =
      string_to_ast("""
      repo().insert_all("recipes", rows)
      repo().update_all(query, set: [size: 1])
      repo.delete!(recipe)
      repo().all(query)
      """)

    assert [operation_insert: 1, operation_update: 2, operation_delete: 3] ==
             AstParser.parse(ast)
  end

  describe "safe SQL" do
    @safe_sql [
      ~S|"ALTER TABLE recipes VALIDATE CONSTRAINT positive_size"|,
      ~S|"alter table if exists only public.recipes validate constraint positive_size;"|,
      ~S|"ALTER TABLE \"#{prefix()}\".recipes VALIDATE CONSTRAINT \"#{name}\""|,
      ~S|"ALTER TABLE a VALIDATE CONSTRAINT b; ALTER TABLE a VALIDATE CONSTRAINT c"|,
      ~s|"""\n  ALTER TABLE recipes\n  VALIDATE CONSTRAINT positive_size\n"""|,
      ~S|"SET LOCAL lock_timeout TO '5s'"|,
      ~S|"SET lock_timeout = #{timeout}"|,
      ~S|"set session statement_timeout = 0"|,
      ~S|"SET LOCAL TIME ZONE 'UTC'"|,
      ~S|"SET maintenance_work_mem TO '1GB'"|,
      ~S|"RESET lock_timeout"|,
      ~S|"COMMENT ON TABLE recipes IS 'DROP TABLE recipes; it''s only a text'"|,
      ~S|"CREATE EXTENSION IF NOT EXISTS citext"|,
      ~S|~s(CREATE EXTENSION "uuid-ossp" WITH SCHEMA public)|,
      ~S|"CREATE SCHEMA IF NOT EXISTS archive"|,
      ~S|"CREATE TYPE mood AS ENUM ('good', 'bad')"|,
      ~S|"SELECT 1"|,
      ~S|""|
    ]

    test "is not detected" do
      for sql <- @safe_sql,
          code <- ["execute #{sql}", "execute #{sql}, #{sql}", "repo().query!(#{sql})"] do
        assert [] == code |> string_to_ast() |> AstParser.parse(), code
      end
    end

    # It took more than 10 seconds when strings were removed with a complicated regex
    @tag timeout: 10_000
    test "is recognised quickly in a very long text" do
      text = String.duplicate("it''s long ", 400_000)

      for {sql, expected} <- [
            {"COMMENT ON TABLE recipes IS '#{text}'", []},
            {"INSERT INTO recipes VALUES ('#{text}')", [raw_sql_executed: 1]}
          ] do
        assert expected == AstParser.parse({:execute, [line: 1], [sql]})
      end
    end

    @tag timeout: 10_000
    test "is checked quickly if it has a very long word" do
      word = String.duplicate("a", 200_000)
      assert [] == AstParser.parse({:execute, [line: 1], ["SELECT #{word}"]})

      assert [raw_sql_executed: 1] ==
               AstParser.parse({:execute, [line: 1], ["SELECT #{word}(1)"]})
    end

    test "is detected together with other SQL" do
      for sql <- @safe_sql,
          code <- [~s|execute #{sql} <> "; DROP TABLE recipes"|, "execute #{sql}, sql"] do
        assert [raw_sql_executed: 1] == code |> string_to_ast() |> AstParser.parse(), code
      end
    end

    test "does not include similar SQL that may be dangerous" do
      for sql <- [
            ~S|"ALTER TABLE recipes ADD CONSTRAINT a CHECK (b > 0) NOT VALID, VALIDATE CONSTRAINT a"|,
            ~S|"ALTER TABLE recipes VALIDATE CONSTRAINT a, DROP COLUMN b"|,
            ~S|"ALTER TABLE recipes #{action}"|,
            ~S|"SET LOCAL session_replication_role = replica"|,
            ~S|"SET SESSION lock_wait_timeout = 5, foreign_key_checks = 0"|,
            ~S|"SET ROLE admin"|,
            ~S|"DROP EXTENSION citext"|,
            ~S|"DROP TYPE mood"|,
            ~S|"ALTER TYPE mood ADD VALUE 'ok'"|,
            ~S|"CREATE TABLE recipes (id int)"|,
            ~S|"CREATE EXTENSION citext -- comment"|,
            ~S|"DO $$ BEGIN CREATE TYPE mood AS ENUM ('good'); END $$"|,
            ~S|sql|,
            ~S|"#{sql}"|
          ] do
        assert [raw_sql_executed: 1] == "execute #{sql}" |> string_to_ast() |> AstParser.parse(),
               sql
      end
    end
  end

  describe "raw queries" do
    test "are detected in repo and in the SQL adapter" do
      for query <- [
            ~s|repo().query!("UPDATE recipes SET a = 1")|,
            ~s|repo().query("DELETE FROM recipes", [], timeout: :infinity)|,
            ~s|repo.query!("DROP TABLE recipes")|,
            ~s|Repo.query!("TRUNCATE recipes")|,
            ~s|Cookbook.Repo.query_many!("UPDATE a SET b = 1; SELECT 1")|,
            ~s|repo().query_many("SELECT 1; DROP TABLE recipes")|,
            ~s|Ecto.Adapters.SQL.query!(repo(), "UPDATE recipes SET a = 1", [])|,
            ~s|SQL.query(Repo, "UPDATE recipes SET a = 1")|,
            ~s|Enum.each(queries, &repo().query!/1)|,
            ~s|repo().query!(sql)|,
            ~s|Ecto.Adapters.SQL.query!(repo(), sql)|,
            ~s|repo().query!(@sql, [1])|
          ] do
        assert [raw_sql_executed: 1] == query |> string_to_ast() |> AstParser.parse(), query
      end
    end

    test "are not detected if they only read data" do
      for sql <- [
            ~S|"SELECT id FROM recipes WHERE name = $1 AND size IN (1, 2) ORDER BY id"|,
            ~S|"select count(*), max(id) from recipes"|,
            ~S|"SELECT EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'citext');"|,
            ~S|"SELECT to_regclass($1) IS NOT NULL"|,
            ~S|"SELECT name FROM recipes WHERE name = 'random() INTO; DROP TABLE recipes'"|,
            ~S|"SELECT name FROM #{table} WHERE id > $1"|,
            ~S|~s(SELECT id::text FROM recipes)|,
            ~S|"SELECT id " <> "FROM recipes"|,
            ~s|"""\n  SELECT id\n  FROM recipes\n"""|
          ] do
        for query <- ["repo().query!(#{sql})", "Ecto.Adapters.SQL.query!(repo(), #{sql}, [])"] do
          assert [] == query |> string_to_ast() |> AstParser.parse(), query
        end
      end
    end

    test "are detected if SELECT may do more than reading" do
      for sql <- [
            ~S|"SELECT setval('recipes_id_seq', 100)"|,
            ~S|"SELECT pg_advisory_lock(1)"|,
            ~S|"SELECT create_hypertable('recipes', 'time')"|,
            ~S|"SELECT \"backfill\"(id) FROM recipes"|,
            ~S|"SELECT cookbook.backfill (id) FROM recipes"|,
            ~S|"SELECT #{function}(id) FROM recipes"|,
            ~S|"SELECT * INTO new_recipes FROM recipes"|,
            ~S|"SELECT id FROM recipes FOR UPDATE"|,
            ~S|"SELECT id FROM recipes LOCK IN SHARE MODE"|,
            ~S|"SELECT id FROM recipes FOR NO KEY UPDATE SKIP LOCKED"|,
            ~S|"SELECT 1; DELETE FROM recipes"|,
            ~S|"SELECT E'it\\'s', backfill(), 'x'"|,
            ~S|"SELECT $$it's$$, backfill(), $$it's$$"|,
            ~S|"SELECT 1 -- it's\n , backfill() -- it's"|,
            ~S|"SELECT backfill/**/()"|,
            ~S|"WITH x AS (DELETE FROM recipes RETURNING id) SELECT id FROM x"|,
            ~S|"#{sql}"|,
            ~S|"SELECT id FROM " <> sql|
          ] do
        query = "repo().query!(#{sql})"
        assert [raw_sql_executed: 1] == query |> string_to_ast() |> AstParser.parse(), query
      end
    end

    test "are not reported twice in a function given to execute" do
      ast =
        string_to_ast("""
        execute(fn ->
          repo().query!("UPDATE recipes SET a = 1")
          repo().update_all(Recipe, set: [a: 1])
        end)
        """)

      assert [operation_update: 3, raw_sql_executed: 1] == AstParser.parse(ast)
    end

    test "are not reported twice in functions captured for execute" do
      ast =
        string_to_ast("""
        def change, do: execute(&execute_up/0, &execute_down/0)
        defp execute_up, do: repo().query!("UPDATE recipes SET a = 1")
        defp execute_down, do: repo().query!("UPDATE recipes SET a = 2")
        defp other, do: repo().query!("UPDATE recipes SET a = 3")
        """)

      assert [raw_sql_executed: 1, raw_sql_executed: 4] == AstParser.parse(ast)
    end

    test "are not detected in functions of other modules" do
      for code <- ["query(x)", "query!(repo(), x)", "conn.query", "Search.run(\"x\")"] do
        assert [] == code |> string_to_ast() |> AstParser.parse(), code
      end
    end
  end

  test "detects default of timestamps" do
    ast =
      string_to_ast("""
      alter table(:recipes) do
        timestamps(default: fragment("now()"))
        timestamps(null: false, default: fragment("clock_timestamp()"))
        timestamps()
        timestamps(type: :utc_datetime)
      end
      """)

    assert [
             column_added_with_default: 2,
             column_added_with_default: 3,
             column_volatile_default: 3,
             required_column_added: 4,
             required_column_added: 5
           ] == AstParser.parse(ast)

    ast_create = string_to_ast("create table(:recipes), do: timestamps(default: fragment(sql))")
    assert [] == AstParser.parse(ast_create)
  end

  test "detects required column added" do
    for column <- [
          "add :size, :integer, null: false",
          "add(:size, :integer, [{:null, false} | opts])",
          "add_if_not_exists :size, :integer, null: false",
          "add :size, @type, null: false",
          "add :id, :bigint, primary_key: true",
          "add :cookbook_id, references(:cookbooks, validate: false), null: false",
          "timestamps()",
          "timestamps",
          "timestamps(type: :utc_datetime, updated_at: false)",
          "timestamps(null: false)",
          "timestamps(@options)"
        ] do
      assert [required_column_added: 2] == parse_in_alter(column), column
    end

    assert [column_added_with_default: 2, required_column_added: 2] ==
             parse_in_alter("add :size, :integer, null: false, default: nil")
  end

  test "does not detect required column added to a new table with prefix/0" do
    ast =
      string_to_ast("""
      create table(:recipes, prefix: prefix())
      alter table(:recipes, prefix: prefix()), do: timestamps()
      """)

    assert [] == AstParser.parse(ast)
  end

  test "does not detect required column added if existing rows get a value" do
    for column <- [
          "add :size, :integer",
          "add :size, :integer, null: true",
          "add :size, :integer, null: @null",
          "add :size, :integer, options",
          "add :id, :bigint, primary_key: false",
          "timestamps(null: true)",
          "timestamps(null: @null)"
        ] do
      assert [] == parse_in_alter(column), column
    end

    for {column, type} <- [
          {"add :size, :integer, null: false, default: 1", :column_added_with_default},
          {"add :size, :integer, null: false, default: false", :column_added_with_default},
          {"timestamps(default: fragment(\"now()\"))", :column_added_with_default},
          {"add :size, :serial, null: false", :column_volatile_default},
          {"add :id, :bigserial, primary_key: true", :column_volatile_default},
          {"add :size, :identity, null: false", :generated_column_added},
          {"add :size, :integer, null: false, generated: \"ALWAYS AS (a) STORED\"",
           :generated_column_added}
        ] do
      assert [{type, 2}] == parse_in_alter(column), column
    end

    virtual = "add :size, :integer, null: false, generated: \"ALWAYS AS (a) VIRTUAL\""
    assert [] == parse_in_alter(virtual)
  end

  test "detects column removed" do
    ast1 = string_to_ast("remove(:size, :string)")
    assert [column_removed: 1] == AstParser.parse(ast1)

    ast2 = string_to_ast("remove :size, :string, default: \"big\"")
    assert [column_removed: 1] == AstParser.parse(ast2)

    ast3 = string_to_ast("remove_if_exists :size, :string")
    assert [column_removed: 1] == AstParser.parse(ast3)
  end

  test "detects table dropped" do
    ast1 = string_to_ast("drop_if_exists table(:recipes), mode: :cascade")
    ast2 = string_to_ast("drop_if_exists table(:recipes)")
    ast3 = string_to_ast("drop table(:recipes), mode: :cascade")
    ast4 = string_to_ast("drop table(:recipes)")

    assert [table_dropped: 1] == AstParser.parse(ast1)
    assert [table_dropped: 1] == AstParser.parse(ast2)
    assert [table_dropped: 1] == AstParser.parse(ast3)
    assert [table_dropped: 1] == AstParser.parse(ast4)
  end

  describe "tables created in the same migration" do
    test "does not detect dangers that apply only to existing tables" do
      ast =
        string_to_ast("""
        create table(:recipes) do
          add :name, :text
        end

        create index(:recipes, [:name])
        create unique_index("recipes", [:name], name: :recipes_unique_name)
        create constraint(:recipes, :name_not_empty, check: "name != ''")

        alter table(:recipes) do
          add :identifier, :uuid, default: fragment("gen_random_uuid()")
          add :number, :identity
          add :size, :integer, null: false
          timestamps()
        end
        """)

      assert [] == AstParser.parse(ast)
    end

    test "detects other dangers" do
      ast =
        string_to_ast("""
        create table(:recipes)
        create index(:recipes, [:a, :b, :c, :d])

        alter table(:recipes) do
          add :details, :json
          add :author_id, references(:authors)
        end
        """)

      assert [many_columns_index: 2, json_column_added: 5, column_reference_added: 6] ==
               AstParser.parse(ast)
    end

    test "detects dangers in other tables" do
      ast =
        string_to_ast("""
        create table(:recipes)
        create index(:ingredients, [:name])
        create index(:recipes, [:name], prefix: :archive)
        create constraint(:ingredients, :name_not_empty, check: "name != ''")

        alter table(:ingredients) do
          add :size, :integer, default: 1
        end
        """)

      assert [
               index_not_concurrently: 2,
               index_not_concurrently: 3,
               check_constraint_added: 4,
               column_added_with_default: 7
             ] == AstParser.parse(ast)
    end

    test "compares prefixes and module attributes" do
      ast =
        string_to_ast("""
        create table(:recipes, prefix: "archive")
        create index(:recipes, [:name], prefix: :archive)
        create index(:recipes, [:name])
        create table(@table, primary_key: false)
        create index(@table, [:name])
        create index(@other_table, [:name])
        """)

      assert [index_not_concurrently: 3, index_not_concurrently: 6] == AstParser.parse(ast)
    end

    test "detects dangers in a table renamed to a name of a created one" do
      ast =
        string_to_ast("""
        create table(:recipes)
        rename table(:recipes), to: table(:new_recipes)
        rename table(:big_recipes), to: table(:recipes)
        create index(:recipes, [:name])
        """)

      assert [table_renamed: 2, table_renamed: 3, index_not_concurrently: 4] ==
               AstParser.parse(ast)
    end

    test "handles a renamed index" do
      ast =
        string_to_ast("""
        create table(:recipes)
        rename index(:ingredients, [:name]), to: "ingredients_name"
        rename unique_index(:ingredients, [:name]), to: "ingredients_unique_name"
        rename ingredients_index, to: "ingredients_other_name"
        rename index(:ingredients, [:size]), to: :ingredients_size
        rename unique_index(:ingredients, [:size]), to: :ingredients_unique_size
        create index(:recipes, [:name])
        """)

      assert [] == AstParser.parse(ast)
    end

    test "detects dangers in tables created conditionally" do
      for condition <- [
            "unless table_exists?(), do: create(table(:recipes))",
            "table_exists?() || create(table(:recipes))",
            "case table_exists?() do\n  false -> create(table(:recipes))\nend",
            "if new?() do\n  create table(:recipes)\nend"
          ] do
        ast = string_to_ast("create index(:recipes, [:name])\n" <> condition)
        assert [index_not_concurrently: 1] == AstParser.parse(ast), condition
      end
    end

    test "detects dangers in tables created in other functions" do
      ast =
        string_to_ast("""
        defmodule Other do
          def change, do: create(table(:recipes))
        end

        defmodule AddIndex do
          def change do
            create index(:recipes, [:name])
          end

          defp unused, do: create(table(:recipes))
        end

        defmodule CreateTable do
          def change, do: create(table(:recipes))
          defp add_index, do: create(index(:recipes, [:name]))
        end
        """)

      assert [index_not_concurrently: 7, index_not_concurrently: 15] == AstParser.parse(ast)
    end

    test "detects dangers if a table is renamed to a name that can't be read" do
      ast =
        string_to_ast("""
        def change do
          create table(:recipes)
          rename table(:big), to: table(name)
          create index(:recipes, [:name])
        end
        """)

      assert [table_renamed: 3, index_not_concurrently: 4] == AstParser.parse(ast)
    end

    test "handles a table in a variable or from a function" do
      for table <- ["table", "recipes", "recipes_table()"] do
        ast =
          string_to_ast("""
          def change do
            create #{table}
            rename table(:dishes), to: #{table}

            alter #{table} do
              add :uid, :uuid, default: fragment("gen_random_uuid()")
              add :number, :identity
            end
          end
          """)

        dangers = AstParser.parse(ast)
        assert {:column_added_with_default, 6} in dangers
        assert {:column_volatile_default, 6} in dangers
        assert {:generated_column_added, 7} in dangers
      end
    end

    test "detects dangers if it is not known that the table is new" do
      ast =
        string_to_ast("""
        create_if_not_exists table(:recipes)
        create index(:recipes, [:name])
        create table(table_name)
        create index(table_name, [:name])
        create table(:ingredients, opts)
        create index(:ingredients, [:name])
        create table(:dishes, [{:primary_key, false} | opts])
        create index(:dishes, [:name])
        create table(:sauces, [{:prefix, "archive"} | opts])
        create index(:sauces, [:name])
        create index(:sauces, [:name], prefix: "archive")
        """)

      assert [
               index_not_concurrently: 2,
               index_not_concurrently: 4,
               index_not_concurrently: 6,
               index_not_concurrently: 8,
               index_not_concurrently: 10
             ] == AstParser.parse(ast)
    end
  end

  test "treats options that are not a literal list as not given" do
    index = string_to_ast("create index(:recipes, [:cuisine], opts)")
    index_many_columns = string_to_ast("create index(:recipes, [:a, :b, :c, :d], opts())")
    constraint = string_to_ast("create constraint(:recipes, :price_must_be_positive, opts)")

    assert [index_not_concurrently: 1] == AstParser.parse(index)

    assert [index_not_concurrently: 1, many_columns_index: 1] ==
             AstParser.parse(index_many_columns)

    assert [check_constraint_added: 1] == AstParser.parse(constraint)

    alter_table =
      string_to_ast("""
      alter table(:recipes) do
        add :taste, :text, opts
        add :cookbook_id, references(:cookbooks, opts)
        add :author_id, references(:authors, opts), null: false
        modify :size, :integer, @opts
      end
      """)

    assert [
             column_reference_added: 3,
             column_reference_added: 4,
             column_type_changed: 5,
             required_column_added: 4
           ] == AstParser.parse(alter_table)
  end

  defp parse_in_alter(column) do
    "alter table(:recipes) do\n  #{column}\nend" |> string_to_ast() |> AstParser.parse()
  end

  defp parse_column_with_default(sql) do
    """
    alter table(:recipes) do
      add :value, :text, null: false, default: fragment(#{sql})
    end
    """
    |> string_to_ast()
    |> AstParser.parse()
    |> DatabaseConfig.reject_safe_operations(engine: :postgres, version: 10)
  end

  defp string_to_ast(string) do
    Code.string_to_quoted!(string)
  end
end
