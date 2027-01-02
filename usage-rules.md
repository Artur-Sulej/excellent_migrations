# Rules for working with excellent_migrations

This package finds operations in Ecto migrations that can block a table for a long time or break running instances of the application during a deployment.

## Checking migrations

- Create migrations with `mix ecto.gen.migration`. Don't make up a timestamp, because the project may be configured to not check old migrations.
- After you create or change a migration, run `mix excellent_migrations.check_safety --paths priv/repo/migrations/20260101000000_example.exs`. Separate many paths with commas.
- Each warning tells why the operation is dangerous and how to fix it. Examples are in `deps/excellent_migrations/README.md`, in the section that the warning links to. Read it before you change the migration.
- Fix the migration. Don't hide a warning only to make the check pass.

## Writing safe migrations

- Operations on a table created in the same function are safe, because nobody uses the table yet. The rules below are for existing tables.
- **Index (Postgres)**: use `concurrently: true`, with nothing else in the migration:

  ```elixir
  defmodule MyApp.Repo.Migrations.AddIndexToRecipes do
    use Ecto.Migration

    @disable_ddl_transaction true
    @disable_migration_lock true

    def change do
      create index(:recipes, [:slug], concurrently: true)
    end
  end
  ```

  If it fails, an invalid index stays in the database. Drop it before the migration is run again, and don't use `create_if_not_exists`, because it would skip the invalid index.

- **Constraint and foreign key (Postgres)**: add them with `validate: false`. Then run `ALTER TABLE ... VALIDATE CONSTRAINT ...` with `execute` in a separate migration, never in the same one.
- **Required column**: `null: false` needs a `default`, and so does `timestamps()`. If no single value fits all rows, add the column without `null: false`, backfill it, and set `NOT NULL` later.
- **Removing a column or a table**: first deploy code that doesn't use it, and remove it from the database in the next deployment. Tell the user that it takes two deployments. If the column is `null: false` without a default, allow `NULL` in it before the first one, because otherwise saving new rows fails.
- **Renaming a column or a table**: don't do it in the database. Use `field :new_name, :string, source: :old_name` or `schema "old_name"`.
- **Changing data**: do it in a separate migration with `@disable_ddl_transaction true`, in small batches, and so that it can be run again after an error. Reading data after a table is changed in the same migration keeps the table locked too.
- **`modify`**: always set `from`, e.g. `modify :title, :text, null: true, from: {:text, null: false}`. It's not reported if the type stays the same, and it can be rolled back. Find the current type, also its size or precision, in earlier migrations. Don't guess it.

## Marking an operation as safe

Some operations are reported also when they are done right, e.g. a column removed in the second deployment. Only if you are sure that it's safe, or the user confirmed it, put a comment above it with the type of the danger:

```elixir
alter table(:recipes) do
  # The code that used it was removed in the previous deployment
  # excellent_migrations:safety-assured-for-next-line column_removed
  remove :size, :integer
end
```

- Put the reason in a separate comment, because the comment for the tool can have only types.
- Don't change config of `excellent_migrations`, e.g. `skip_checks`, `start_after`, `skip_older_than_days`, `small_tables` or `database`, unless the user asks for it. `small_tables` is only for tables that are small and won't grow, e.g. countries, and not for ones that are small only because the application is new.
