# Excellent Migrations

[![CI Tests](https://github.com/artur-sulej/excellent_migrations/workflows/Tests/badge.svg)](https://github.com/artur-sulej/excellent_migrations/actions?query=branch%3Amaster)
[![Module Version](https://img.shields.io/hexpm/v/excellent_migrations.svg)](https://hex.pm/packages/excellent_migrations)
[![Hex Docs](https://img.shields.io/badge/hex-docs-lightgreen.svg)](https://hexdocs.pm/excellent_migrations/)
[![Total Download](https://img.shields.io/hexpm/dt/excellent_migrations.svg)](https://hex.pm/packages/excellent_migrations)
[![License](https://img.shields.io/hexpm/l/excellent_migrations.svg)](https://github.com/artur-sulej/excellent_migrations/blob/master/LICENSE.md)
[![Last Updated](https://img.shields.io/github/last-commit/artur-sulej/excellent_migrations.svg)](https://github.com/artur-sulej/excellent_migrations/commits/master)

Detect potentially dangerous or destructive operations in your database migrations.

## Installation

The package can be installed by adding `:excellent_migrations` to your list of dependencies
in `mix.exs`:

```elixir
def deps do
  [
    {:excellent_migrations, "~> 0.4", only: [:dev, :test], runtime: false}
  ]
end
```

## Documentation

Documentation is available on [Hexdocs](https://hexdocs.pm/excellent_migrations/).

## How It Works

This tool analyzes code (AST) of migration files. You don't have to edit or include any additional
code in your migration files, except for occasionally adding a config comment
for [assuring safety](#assuring-safety).

## How to use it

There are multiple ways to integrate with Excellent Migrations.

### Credo check

Excellent Migrations provides a custom, ready-to-use check for [Credo](https://github.com/rrrene/credo).

Add `ExcellentMigrations.CredoCheck.MigrationsSafety` and include your migrations folder in your
`.credo.exs` file:

```elixir
%{
  configs: [
    %{
      files: %{
        included: [
          "priv/repo/migrations", # <-- add this
          # …
        ]
      },
      # …
      checks: %{
        enabled: [
          {ExcellentMigrations.CredoCheck.MigrationsSafety, []},  # <-- and this
          # …
        ]
      }
    }
  ]
}
```


Each issue tells why the operation is dangerous and how to fix it:

```
  Warnings - please take a look
┃
┃ [W] ↗ Json column added. In Postgres, type `json` has no equality operator, so queries with
┃       `SELECT DISTINCT` can fail. Fix: Use `:jsonb`. More:
┃       https://github.com/Artur-Sulej/excellent_migrations/blob/v0.4.0/README.md#adding-a-json-column
┃       priv/repo/migrations/20211024133700_create_recipes.exs:13 #(Cookbook.Repo.Migrations.CreateRecipes.up)
```

### mix task

`mix excellent_migrations.check_safety`

This mix task analyzes migrations. It explains each type of danger that was found, tells how to fix it,
and lists all places:

```
[warning] Index not concurrently
  Why: It blocks writes to the table until it's done. In MySQL it's reported only for indexes on
       expressions.
  Fix: In Postgres, use `concurrently: true` in a separate migration with
       `@disable_ddl_transaction true` and `@disable_migration_lock true`. In MySQL, do it when
       there is little traffic.
  More: https://github.com/Artur-Sulej/excellent_migrations/blob/v0.4.0/README.md#adding-an-index-non-concurrently
  Found in:
    priv/repo/migrations/20211024133705_create_index_on_veggies.exs:4
    priv/repo/migrations/20211026080012_create_index_on_recipes.exs:7

Potentially dangerous operations: 2, files: 2
Dangerous migrations older than 30 days: 2. If they were already run, you can skip them with `skip_older_than_days` in config: https://github.com/Artur-Sulej/excellent_migrations/blob/v0.4.0/README.md#existing-migrations
Some are reported also after the fix, e.g. a column removed in the second deployment.
After you make sure that an operation is safe, mark it as safe: https://github.com/Artur-Sulej/excellent_migrations/blob/v0.4.0/README.md#assuring-safety
You can also read it offline in deps/excellent_migrations/README.md
```

If any danger is detected, the task exits with code 1, so you can use it in CI. To check only chosen files, list them
separated with commas:

`mix excellent_migrations.check_safety --paths priv/repo/migrations/20211024133700_create_recipes.exs`

### GitHub Actions

In GitHub Actions each warning is also shown next to its line of code in the pull request. It works automatically, both in the mix task and in the Credo check:

```yaml
- name: Check migrations
  run: mix excellent_migrations.check_safety
```

GitHub shows at most 10 warnings from one step. The log always has all of them. If you run the task in your own container, so that it doesn't have the variable `GITHUB_ACTIONS`, add option `--format github`. To turn it off, e.g. because you already use another tool for it, clear the variable: `GITHUB_ACTIONS= mix credo`.

To check only migrations that are added or changed in the pull request, no matter how old they are:

```yaml
- uses: actions/checkout@v7
  with:
    # Changes are compared with the target branch, so it has to be fetched too
    fetch-depth: 0

# Set up Elixir and get dependencies here

- name: Check changed migrations
  run: |
    files=$(git -c core.quotePath=false diff --name-only --relative --diff-filter=d "origin/$GITHUB_BASE_REF..." -- '*/migrations/*.exs')
    if [ -n "$files" ]; then
      mix excellent_migrations.check_safety --paths "$(echo "$files" | paste -s -d , -)"
    fi
```

It works for pull requests, because only they have `GITHUB_BASE_REF`. In other CI tools put the name of your main branch there.

### migration task

`mix excellent_migrations.migrate`

Running this task will first analyze migrations. If no dangers are detected it will proceed and
run `mix ecto.migrate`. If there are any, it will print errors and stop.

All migrations are analyzed, also the ones that were already run, so in an existing project [skip old ones](#existing-migrations)
first. The task doesn't know which ones were run. If a skipped migration was not, it's run without analyzing it.

Options are passed to `mix ecto.migrate`. If `--migrations-path` is one of
them, only this folder is analyzed. Other options, e.g. `--repo`, don't change what is analyzed.

### AI tools

The package has a file with rules for AI tools, `deps/excellent_migrations/usage-rules.md`. They tell how to write safe migrations and not to hide warnings without a reason. To add them to your `AGENTS.md`, use [usage_rules](https://hex.pm/packages/usage_rules):

```elixir
# In `project` in mix.exs
usage_rules: [file: "AGENTS.md", usage_rules: [:excellent_migrations]]
```

Then run `mix usage_rules.sync`. Or put a link to this file in `AGENTS.md` yourself.

### Code

You can also use it in code. To do so, you need to get source code and AST of your migration file,
e.g. via `File.read!/1`
and [`Code.string_to_quoted/2`](https://hexdocs.pm/elixir/Code.html#string_to_quoted/2). Then
pass them to `ExcellentMigrations.DangersDetector.detect_dangers(ast, source_code)`. It will return a keyword
list containing danger types and lines where they were detected.

## Checks

Potentially dangerous operations:

- [Adding a check constraint](#adding-a-check-constraint)
- [Adding a column with a default value](#adding-a-column-with-a-default-value)
- [Adding a generated column](#adding-a-generated-column)
- [Adding a reference or foreign key](#adding-a-reference-or-foreign-key)
- [Adding a required column without a default](#adding-a-required-column-without-a-default)
- [Backfilling data](#backfilling-data)
- [Changing the type of a column](#changing-the-type-of-a-column)
- [Column with volatile default](#column-with-volatile-default)
- [Dropping a table](#dropping-a-table)
- [Executing SQL directly](#executing-sql-directly)
- [Removing a column](#removing-a-column)
- [Renaming a column](#renaming-a-column)
- [Renaming a table](#renaming-a-table)
- [Setting NOT NULL on an existing column](#setting-not-null-on-an-existing-column)

Postgres-specific checks, turned off if you use [MySQL or MariaDB](#database):

- [Adding a json column](#adding-a-json-column)
- [Adding an index concurrently with other changes](#adding-an-index-concurrently-with-other-changes)
- [Adding an index concurrently without disabling lock or transaction](#adding-an-index-concurrently-without-disabling-lock-or-transaction)
- [Adding an index non-concurrently](#adding-an-index-non-concurrently)

Best practices:

- [Keeping non-unique indexes to three columns or less](#keeping-non-unique-indexes-to-three-columns-or-less)

[Optional checks](#optional-checks), turned off by default:

- [Adding a `string` column](#adding-a-string-column)
- [Dropping an index](#dropping-an-index)
- [Irreversible migration](#irreversible-migration)
- [Unused config comment](#unused-config-comment)

You can also [disable specific checks](#disable-checks) and list [small tables](#small-tables), for which most of these operations are safe.

### Removing a column

If Ecto is still configured to read a column in any running instances of the application, then queries will fail when loading data into your structs. This can happen in multi-node deployments or if you start the application before running migrations.

**BAD ❌**

```elixir
# Without a code change to the Ecto Schema

def change do
  alter table("recipes") do
    remove :no_longer_needed_column
  end
end
```

**GOOD ✅**

Safety can be assured if the application code is first updated to remove references to the column so it's no longer loaded or queried. Then, the column can safely be removed from the table.

1. If the column is `NOT NULL` and has no default, allow `NULL` in it. Otherwise saving new rows fails after the next step, because Ecto doesn't send this column anymore.
1. Deploy code change to remove references to the field.
1. Deploy migration change to remove the column.

Migration before the first deployment, only for a `NOT NULL` column without a default. It's safe, because the type stays the same:

```elixir
def change do
  alter table("recipes") do
    modify :no_longer_needed_column, :string, null: true, from: {:string, null: false}
  end
end
```

First deployment:

```diff
# First deploy, in the Ecto schema

defmodule Cookbook.Recipe do
  schema "recipes" do
-   field :no_longer_needed_column, :string
  end
end
```

Second deployment:

```elixir
def change do
  alter table("recipes") do
    remove :no_longer_needed_column
  end
end
```

---

### Adding a column with a default value

Adding a column with a default value to an existing table may cause the table to be rewritten. During this time, reads and writes are blocked in Postgres. MySQL blocks writes if the default is an expression or a map, e.g. `default: %{}`. For other defaults old versions of MySQL and MariaDB allow writes, but it takes long in a large table.

This is safe in Postgres 11+, MySQL 8.0.12+ and MariaDB 10.3.2+, so it's reported only if an older version is [configured](#database). The exceptions are [volatile defaults](#column-with-volatile-default) and maps in MySQL, e.g. `default: %{}`.

**BAD ❌**

```elixir
def change do
  alter table("recipes") do
    add :favourite, :boolean, default: false
    # This took 10 minutes for 100 million rows with no fkeys,

    # Obtained an AccessExclusiveLock on the table, which blocks reads and
    # writes.
  end
end
```

**GOOD ✅**

Add the column first, then alter it to include the default.

First migration:

```elixir
def change do
  alter table("recipes") do
    add :favourite, :boolean
    # This took 0.27 milliseconds for 100 million rows with no fkeys,
  end
end
```

Second migration:

```elixir
def change do
  alter table("recipes") do
    modify :favourite, :boolean, default: false, from: {:boolean, default: nil}
    # This took 0.28 milliseconds for 100 million rows with no fkeys,
  end
end
```

Existing rows have `NULL` in the new column until you [backfill](#backfilling-data) them. That's why the first migration can't have `null: false`: in Postgres it would fail. You can [set it](#setting-not-null-on-an-existing-column) after the backfill.

Schema change to read the new column:

```diff
schema "recipes" do
+ field :favourite, :boolean, default: false
end
```

---

### Adding a generated column

Adding a stored generated column or an identity column to an existing table causes the table to be rewritten, because the value has to be saved in every row. During this time, reads and writes are blocked in Postgres, and writes are blocked in MySQL and MariaDB.

**BAD ❌**

```elixir
def change do
  alter table("recipes") do
    add :slug, :text, generated: "ALWAYS AS (lower(name)) STORED"
    add :number, :integer, generated: "BY DEFAULT AS IDENTITY"
    add :position, :identity
  end
end
```

**GOOD ✅**

In Postgres 18+, MySQL and MariaDB use a virtual generated column. It's computed when it's read, so the table is not rewritten.

```elixir
def change do
  alter table("recipes") do
    # Postgres 18+
    add :slug, :text, generated: "ALWAYS AS (lower(name)) VIRTUAL"

    # MySQL and MariaDB, Ecto adds "AS" itself
    add :slug, :string, generated: "(lower(name)) VIRTUAL"
  end
end
```

Otherwise, take a phased approach:

1. Add a regular column
1. In application code or in a trigger, write to the new column
1. [Backfill](#backfilling-data) existing rows

Creating a new table with such columns is safe, because it does not contain any records.

---

### Adding a reference or foreign key

Adding a foreign key blocks writes on both tables. If the column is added at the same time, Postgres blocks reads from its table too.

**BAD ❌**

```elixir
def change do
  alter table("recipes") do
    add :cookbook_id, references("cookbooks")
    # Obtains a ShareRowExclusiveLock which blocks writes on both tables
  end
end
```


**GOOD ✅**

It works only in Postgres. In MySQL and MariaDB Ecto raises an error for `validate: false` in `references`.

In the first migration

```elixir
def change do
  alter table("recipes") do
    add :cookbook_id, references("cookbooks", validate: false)
    # Obtains a ShareRowExclusiveLock which blocks writes on both tables.
  end
end
```

In the second migration

```elixir
def change do
  execute "ALTER TABLE recipes VALIDATE CONSTRAINT recipes_cookbook_id_fkey", ""
  # Obtains a ShareUpdateExclusiveLock which doesn't block reads or writes
end
```

These migrations can be in the same deployment, but make sure they are separate migrations.

**Note on empty tables**: when the table creating the referenced column is empty, you may be able to
create the column and validate at the same time since the time difference would be milliseconds
which may not be noticeable, no matter if you have 1 million or 100 million records in the referenced table.

**Note on populated tables**: the biggest difference depends on your scale. For 1 million records in
both tables, you may lock writes to both tables when creating the column for milliseconds
(you should benchmark for yourself) which could be acceptable for you. However, once your table has
100+ million records, the difference becomes seconds which is more likely to be felt and cause timeouts.
The differentiating metric is the time that both tables are locked from writes. Therefore, err on the side
of safety and separate constraint validation from referenced column creation when there is any data in the table.

---

### Adding a required column without a default

Existing rows have no value for a new `NOT NULL` column. If the table has any rows, the migration fails in Postgres. MySQL and MariaDB fill existing rows with e.g. `0` or an empty string. For dates MySQL fails, and MariaDB saves `0000-00-00`. It works on an empty table, so usually the problem shows up only in production.

There is also another problem in every database: until the new code is deployed, running instances of the application don't know the column, so saving new rows fails.

**BAD ❌**

```elixir
def change do
  alter table("recipes") do
    add :servings, :integer, null: false

    # They are required too, unless `null: true` is set
    timestamps()
  end
end
```

**GOOD ✅**

If one value fits all existing rows, set it as the default:

```elixir
def change do
  alter table("recipes") do
    add :servings, :integer, null: false, default: 1
    timestamps(default: fragment("now()"))
  end
end
```

It's safe in newer databases. In older ones it may [rewrite the table](#adding-a-column-with-a-default-value).

Otherwise, take a phased approach:

1. Add the column without `null: false`
1. In application code, save the new column
1. [Backfill](#backfilling-data) existing rows
1. [Set NOT NULL](#setting-not-null-on-an-existing-column)

```elixir
def change do
  alter table("recipes") do
    add :servings, :integer
    timestamps(null: true)
  end
end
```

---

### Column with volatile default

If the default value is volatile (e.g., `clock_timestamp()`, `uuid_generate_v4()`, `random()`) each row will need to be updated with the value calculated at the time `ALTER TABLE` is executed.

**BAD ❌**

```elixir
def change do
  alter table(:recipes) do
    add(:identifier, :uuid, default: fragment("uuid_generate_v4()"))
  end
end
```

**GOOD ✅**

To avoid a potentially lengthy update operation, particularly if you intend to fill the column with mostly nondefault values anyway, it may be preferable to:
1. add the column with no default
1. set the default in the next migration, with `modify`. It's safe, because it doesn't change existing rows
1. [backfill](#backfilling-data) existing rows

Also creating a new table with column with volatile default is safe, because it does not contain any records.

Columns with type `:serial` or `:bigserial` have a volatile default too, because it's taken from a sequence.

MariaDB 10.3+ doesn't rewrite the table, but it saves the same value in all existing rows, so e.g. identifiers are not unique. Use the approach above there too.

Defaults that are the same for all rows, e.g. `now()`, `CURRENT_TIMESTAMP` or `'{}'::jsonb`, are not volatile, so they are not reported by this check.

---

### Backfilling data

Ecto creates a transaction around each migration, and backfilling in the same transaction that alters a table keeps the table locked for the duration of the backfill.
Also, running a single query to update data can cause issues for large tables.

In Postgres the same applies to reading data after a table is changed in the same migration, e.g. with `repo().all(query)` or `SELECT`. It's reported as `query_while_table_locked`. A query before the change, or in a migration that doesn't change any table, doesn't block reads and writes. All functions apart from `down` are checked in the order in which they are written, so a query in a function below the change is reported even if it's called before it.

**BAD ❌**


```elixir
defmodule Cookbook.BackfillRecipes do
  use Ecto.Migration
  import Ecto.Query

  def change do
    alter table("recipes") do
      add :new_data, :text
    end

    flush()

    Cookbook.Recipe
    |> where(new_data: nil)
    |> Cookbook.Repo.update_all(set: [new_data: "some data"])
  end
end

```

**GOOD ✅**

Change data in a separate migration, in small batches and without a transaction, so that rows are locked only for a moment:

```elixir
defmodule Cookbook.BackfillRecipes do
  # excellent_migrations:safety-assured-for-this-file operation_update
  use Ecto.Migration
  import Ecto.Query

  @disable_ddl_transaction true
  @batch_size 1000

  def up, do: backfill(0)
  def down, do: :ok

  defp backfill(last_id) do
    query = from r in "recipes", where: r.id > ^last_id, order_by: r.id, limit: @batch_size, select: r.id
    ids = repo().all(query)

    if ids != [] do
      # Rows that are already changed are skipped, so it can be run again after an error
      query = from r in "recipes", where: r.id in ^ids and is_nil(r.new_data)
      repo().update_all(query, set: [new_data: "some data"])
      backfill(List.last(ids))
    end
  end
end
```

Make sure that the migration can be run again. Without a transaction, batches finished before an error are not rolled back. For example, `price * 100` would be applied twice to the same rows, and inserted rows would be duplicated, unless there is a unique index and `on_conflict: :nothing`.

MySQL and MariaDB never run migrations in a transaction, so this applies to all migrations there.

There are several different strategies to perform safe backfilling. [This article](https://fly.io/phoenix-files/backfilling-data) explains them in great details.

---

### Changing the type of a column

Changing the type of a column may cause the table to be rewritten. During this time, reads and writes are blocked in Postgres, and writes are blocked in MySQL and MariaDB.

**BAD ❌**

Each `modify` is reported, unless option `from` shows that the type stays the same. The changes listed below are safe too, but they are reported, so use [a config comment](#assuring-safety) for them.

Safe in Postgres:

- increasing length on varchar or removing the limit
- changing varchar to text
- changing text to varchar with no length limit
- Postgres 9.2+ - increasing precision (NOTE: not scale) of decimal or numeric columns. eg, increasing 8,2 to 10,2 is safe. Increasing 8,2 to 8,4 is not safe.
- Postgres 9.2+ - changing decimal or numeric to be unconstrained
- Postgres 12+ - changing timestamp to timestamptz when session TZ is UTC

Safe in MySQL/MariaDB:

- increasing length of varchar, unless it crosses 255 bytes. In charset `utf8mb4` it's 63 characters, so changing 20 to 60 and 100 to 300 is safe, and 50 to 100 is not.

```elixir
def change do
  alter table("recipes") do
    modify :my_column, :boolean, from: :text
  end
end
```

**GOOD ✅**

If the type stays the same and you change only `NULL` or the default, put the current type in `from`:

```elixir
def change do
  alter table("recipes") do
    modify :title, :string, null: true, from: {:string, null: false}
    modify :servings, :integer, default: 1, from: {:integer, default: nil}
  end
end
```

Otherwise, take a phased approach:

1. Create a new column
1. In application code, write to both columns
1. Backfill data from old column to new column
1. In application code, move reads from old column to the new column
1. In application code, remove old column from Ecto schemas.
1. Drop the old column.

---

### Dropping a table

If any running instance of the application still uses the table, its queries will fail. The dropped data can't be restored by rolling the migration back.

**BAD ❌**

```elixir
# Without a code change that stops using the table

def change do
  drop table("recipes")
end
```

**GOOD ✅**

1. Deploy code change to remove everything that uses the table, e.g. Ecto schemas, queries and foreign keys from other tables.
1. Make a backup if you may need the data.
1. Deploy migration change to drop the table, and mark it as [safe](#assuring-safety).

---

### Renaming a column

Ask yourself: "Do I _really_ need to rename a column?". Probably not, but if you must, read on and be aware it requires time and effort.

If Ecto is configured to read a column in any running instances of the application, then queries will fail when loading data into your structs. This can happen in multi-node deployments or if you start the application before running migrations.

There is a shortcut: Don't rename the database column, and instead rename the schema's field name and configure it to point to the database column.

**BAD ❌**

```elixir
# In your schema
schema "recipes" do
  field :summary, :string
end


# In your migration
def change do
  rename table("recipes"), :title, to: :summary
end
```

The time between your migration running and your application getting the new code may encounter trouble.

**GOOD ✅**

**Strategy 1**

Rename the field in the schema only, and configure it to point to the database column and keep the database column the same. Ensure all calling code relying on the old field name is also updated to reference the new field name.

```elixir
defmodule Cookbook.Recipe do
  use Ecto.Schema

  schema "recipes" do
    field :author, :string
    field :preparation_minutes, :integer, source: :prep_min
  end
end
```

```diff
## Update references in other parts of the codebase:
   recipe = Repo.get(Recipe, "my_id")
-  recipe.prep_min
+  recipe.preparation_minutes
```

**Strategy 2**

Take a phased approach:

1. Create a new column
1. In application code, write to both columns
1. Backfill data from old column to new column
1. In application code, move reads from old column to the new column
1. In application code, remove old column from Ecto schemas.
1. Drop the old column.

---

### Renaming a table

Ask yourself: "Do I _really_ need to rename a table?". Probably not, but if you must, read on and be aware it requires time and effort.

If Ecto is still configured to read a table in any running instances of the application, then queries will fail when loading data into your structs. This can happen in multi-node deployments or if you start the application before running migrations.

There is a shortcut: rename the schema only, and do not change the underlying database table name.

**BAD ❌**

```elixir
def change do
  rename table("recipes"), to: table("dish_algorithms")
end
```

**GOOD ✅**

**Strategy 1**

Rename the schema only and all calling code, and don’t rename the table:

```diff
- defmodule Cookbook.Recipe do
+ defmodule Cookbook.DishAlgorithm do
  use Ecto.Schema

  # The name of the table stays the same
  schema "recipes" do
    field :author, :string
    field :preparation_minutes, :integer
  end
end

# and in calling code:
- recipe = Cookbook.Repo.get(Cookbook.Recipe, "my_id")
+ dish_algorithm = Cookbook.Repo.get(Cookbook.DishAlgorithm, "my_id")
```

**Strategy 2**

Take a phased approach:

1. Create the new table. This should include creating new constraints (checks and foreign keys) that mimic behavior of the old table.
1. In application code, write to both tables, continuing to read from the old table.
1. Backfill data from old table to new table
1. In application code, move reads from old table to the new table
1. In application code, remove the old table from Ecto schemas.
1. Drop the old table.

---

### Adding a check constraint

Adding a check constraint blocks reads and writes to the table in Postgres, and blocks writes in MySQL/MariaDB while every row is checked.

**BAD ❌**

```elixir
def change do
  create constraint("ingredients", :price_must_be_positive, check: "price > 0")
  # Creating the constraint with validate: true (the default when unspecified)
  # will perform a full table scan and acquires a lock preventing updates
end
```

**GOOD ✅**

There are two operations occurring:

1. Creating a new constraint for new or updating records
1. Validating the new constraint for existing records

If these commands are happening at the same time, it obtains a lock on the table as it validates the entire table and fully scans the table. To avoid this full table scan, we can separate the operations.

First correct records that break the constraint. Otherwise each update of such a record fails, also if it changes another column.

It works only in Postgres. In MySQL Ecto changes `validate: false` to `NOT ENFORCED`, so the constraint is not checked at all, also for new records. In MariaDB such a migration fails.

In one migration:

```elixir
def change do
  create constraint("ingredients", :price_must_be_positive, check: "price > 0", validate: false)
  # Setting validate: false will prevent a full table scan, and therefore
  # commits immediately.
end
```

In the next migration:

```elixir
def change do
  execute "ALTER TABLE ingredients VALIDATE CONSTRAINT price_must_be_positive", ""
  # Acquires SHARE UPDATE EXCLUSIVE lock, which allows updates to continue
end
```

These can be in the same deployment, but ensure there are 2 separate migrations. In one migration the lock from adding the constraint is kept until the end, so writes, and usually reads too, are blocked during the validation. Other changes of a table, e.g. adding a column, keep a lock too, so don't put them before the validation. That's why it's reported as `constraint_validated_in_same_migration`, also for a [foreign key](#adding-a-reference-or-foreign-key).

Exclusion constraints, e.g. `create constraint("bookings", :no_overlap, exclude: "gist (during WITH &&)")`, are reported too, because reads and writes are blocked until every row is checked. Postgres doesn't support `validate: false` for them, so add them when there is little traffic.

---

### Setting NOT NULL on an existing column

In Postgres, setting NOT NULL on an existing column blocks reads and writes while every row is checked. Just like in [adding a check constraint](#adding-a-check-constraint), there are two operations occurring:

1. Creating a new constraint for new or updating records
1. Validating the new constraint for existing records

To avoid the full table scan, we can separate these two operations.

**BAD ❌**

```elixir
def change do
  alter table("recipes") do
    modify :favourite, :boolean, null: false
  end
end
```

**GOOD ✅**

First make sure that the application code doesn't save `NULL`, and [backfill](#backfilling-data) existing rows. Then add a check constraint without validating it, and validate it in the next migration. This will be functionally equivalent.

Backfill before adding the constraint. Otherwise each update of a row that still has `NULL` fails, also if it changes another column.

In the first migration:

```elixir
def change do
  create constraint("recipes", :favourite_not_null, check: "favourite IS NOT NULL", validate: false)
end
```

This will enforce the constraint in all new rows, but not in existing rows until they are updated.

Then, in the next migration, we'll enforce the constraint on all rows:

```elixir
def change do
  execute "ALTER TABLE recipes VALIDATE CONSTRAINT favourite_not_null", ""
end
```

If you're using Postgres 12+, you can add the NOT NULL to the column after validating the constraint. From the Postgres 12 docs:

> SET NOT NULL may only be applied to a column provided
> none of the records in the table contain a NULL value
> for the column. Ordinarily this is checked during the
> ALTER TABLE by scanning the entire table; however, if
> a valid CHECK constraint is found which proves no NULL
> can exist, then the table scan is skipped.

```elixir
# **Postgres 12+ only**

def up do
  execute "ALTER TABLE recipes VALIDATE CONSTRAINT favourite_not_null"
  execute "ALTER TABLE recipes ALTER COLUMN favourite SET NOT NULL"
  drop constraint("recipes", :favourite_not_null)
end

def down do
  create constraint("recipes", :favourite_not_null, check: "favourite IS NOT NULL", validate: false)
  execute "ALTER TABLE recipes ALTER COLUMN favourite DROP NOT NULL"
end
```

If your constraint fails, then you should consider backfilling data first to cover the gaps in your desired data integrity, then revisit validating the constraint.

---

### Executing SQL directly

Excellent Migrations can’t ensure safety for most raw SQL statements. If Ecto has a function for the same operation, use it, because then it's analyzed. Otherwise make really sure that what you’re doing is safe, then use:

```elixir
defmodule Cookbook.ExecuteRawSql do
  # excellent_migrations:safety-assured-for-this-file raw_sql_executed

  def change do
    execute("...")
  end
end
```

Queries like `repo().query!("...")` and `Ecto.Adapters.SQL.query!(repo(), "...")` are reported too.

Only these statements are known to be safe, so they are not reported:

- `ALTER TABLE ... VALIDATE CONSTRAINT ...`, unless it's [after other changes in the same migration](#adding-a-check-constraint)
- `SET`, `SET LOCAL` and `RESET` of timeouts, e.g. `lock_timeout`, and of time zone and memory settings
- `COMMENT ON`
- `CREATE EXTENSION`, `CREATE SCHEMA` and `CREATE TYPE`
- a simple `SELECT` that only reads data, unless it's [after a change of a table](#backfilling-data). It's also reported if it has e.g. `FOR UPDATE`, `WITH`, a comment or a less common function

It works only for SQL written directly in the call. SQL from a variable or a module attribute is not analyzed, so it's always reported.

---

### Adding an index non-concurrently

In Postgres, creating an index blocks writes to the table until the index is built.

**BAD ❌**

```elixir
def change do
  create index("recipes", [:slug])

  # This obtains a ShareLock on "recipes" which will block writes to the table
end
```

It's safe and not reported for a table created with `create table` in the same function (not inside a condition), because nobody uses the table yet.

An index defined in a variable, a list or another function is reported too, in the line with `index(...)`. It's treated as if it was created right there, so mark it as [safe](#assuring-safety) if it isn't created, or if its table is new.

**GOOD ✅**

With Postgres, instead create the index concurrently which does not block writes. You will need to disable the database transactions to use `CONCURRENTLY`, and since Ecto obtains migration locks through database transactions this also implies that competing nodes may attempt to try to run the same migration (eg, in a multi-node Kubernetes environment that runs migrations before startup). Therefore, some nodes will fail startup for a variety of reasons. 

```elixir
@disable_ddl_transaction true
@disable_migration_lock true

def change do
  create index("recipes", [:slug], concurrently: true)
end
```

The migration may still take a while to run, but reads and updates to rows will continue to work. For example, for 100,000,000 rows it took 165 seconds to run the migration, but SELECTS and UPDATES could occur while it was running.

**Do not have [other changes](#adding-an-index-concurrently-with-other-changes) in the same migration**; only create the index concurrently and separate other changes to later migrations.

If creating the index fails, e.g. because of duplicates in a unique index, Postgres leaves an invalid index with the same name. Queries don't use it, and `create_if_not_exists` skips it as if it was fine. Remove it before you run the migration again: `DROP INDEX CONCURRENTLY recipes_slug_index`.

---

### Adding an index concurrently with other changes

A migration that adds or drops an index concurrently can't run in a transaction. If any of its operations fails, e.g. because of duplicates in a unique index, the ones before it are not rolled back. When you run the migration again, it fails too, because e.g. the column already exists.

**BAD ❌**

```elixir
@disable_ddl_transaction true
@disable_migration_lock true

def change do
  alter table("recipes") do
    add :slug, :text
  end

  create unique_index("recipes", [:slug], concurrently: true)
end
```

**GOOD ✅**

First migration:

```elixir
def change do
  alter table("recipes") do
    add :slug, :text
  end
end
```

Second migration:

```elixir
@disable_ddl_transaction true
@disable_migration_lock true

def change do
  create unique_index("recipes", [:slug], concurrently: true)
end
```

Operations that can be run again, e.g. `add_if_not_exists` and `create_if_not_exists table(...)`, are not reported. Raw SQL is not checked here.

Don't use `create_if_not_exists` for the concurrent index itself. If creating it fails, an [invalid index](#adding-an-index-non-concurrently) stays in the database, and running the migration again would skip it.

---

### Adding an index concurrently without disabling lock or transaction

Migrations that add or drop an index concurrently need to set both `@disable_ddl_transaction` and `@disable_migration_lock` to `true`. [See more](https://hexdocs.pm/ecto_sql/Ecto.Migration.html#index/3-adding-dropping-indexes-concurrently):

**BAD ❌**

```elixir
defmodule Cookbook.AddIndex do
  def change do
    create index(:recipes, [:cookbook_id, :cuisine], concurrently: true)
  end
end
```

**GOOD ✅**

```elixir
defmodule Cookbook.AddIndex do
  @disable_ddl_transaction true
  @disable_migration_lock true

  def change do
    create index(:recipes, [:cookbook_id, :cuisine], concurrently: true)
  end
end
```

If your repo uses advisory locks (`config :cookbook, Cookbook.Repo, migration_lock: :pg_advisory_lock`), `@disable_migration_lock` is not needed. Turn this check off then:

```elixir
config :excellent_migrations, skip_checks: [:index_concurrently_without_disable_migration_lock]
```

---

### Adding a `json` column

In Postgres, there is no equality operator for the json column type, which can cause errors for existing SELECT DISTINCT queries in your application.

**BAD ❌**

```elixir
def change do
  alter table("recipes") do
    add :extra_data, :json
  end
end
```

**GOOD ✅**

Use jsonb instead. Some say it’s like "json" but "**b**etter."

```elixir
def change do
  alter table("recipes") do
    add :extra_data, :jsonb
  end
end
```

---

### Keeping non-unique indexes to three columns or less

**BAD ❌**

Adding a non-unique index with more than three columns rarely improves performance.

```elixir
defmodule Cookbook.AddIndexOnIngredients do
  @disable_ddl_transaction true
  @disable_migration_lock true

  def change do
    create index(:recipes, [:a, :b, :c, :d], concurrently: true)
  end
end
```

**GOOD ✅**

Instead, start an index with columns that narrow down the results the most.

```elixir
defmodule Cookbook.AddIndexOnIngredients do
  @disable_ddl_transaction true
  @disable_migration_lock true

  def change do
    create index(:recipes, [:b, :d], concurrently: true)
  end
end
```

For Postgres, be sure to add them concurrently.

---

### Adding a `string` column

This check is [optional](#optional-checks).

In Postgres, `:string` (`varchar(255)`) is not faster than `:text`, but inserting a value longer than 255 characters fails. See [Don't Do This](https://wiki.postgresql.org/wiki/Don%27t_Do_This#Don.27t_use_varchar.28n.29_by_default) in Postgres wiki.

**BAD ❌**

```elixir
def change do
  alter table("recipes") do
    add :name, :string
  end
end
```

**GOOD ✅**

Use `:text`, or set the limit explicitly if you really need it.

```elixir
def change do
  alter table("recipes") do
    add :name, :text
    add :country_code, :string, size: 2
  end
end
```

---

### Dropping an index

This check is [optional](#optional-checks).

Queries that rely on the dropped index become slow. If the index is replaced with a new one, there may be a period when neither of them exists.

**BAD ❌**

```elixir
def change do
  drop index("recipes", [:cookbook_id])
  create index("recipes", [:cookbook_id, :cuisine])
end
```

**GOOD ✅**

Create the new index first:

```elixir
@disable_ddl_transaction true
@disable_migration_lock true

def change do
  create index("recipes", [:cookbook_id, :cuisine], concurrently: true)
end
```

Check that your queries use the new index, e.g. with `EXPLAIN ANALYZE`. Then drop the old one in another migration:

```elixir
@disable_ddl_transaction true
@disable_migration_lock true

def change do
  drop index("recipes", [:cookbook_id], concurrently: true)
end
```

---

### Irreversible migration

This check is [optional](#optional-checks).

If a migration can't be reversed, `mix ecto.rollback` fails. It happens when there is `up` without `down`, or when `change` has an operation that Ecto can't reverse, e.g. `execute/1`, `remove/1`, `modify` without `:from` or dropping a table.

**BAD ❌**

```elixir
def change do
  execute "CREATE EXTENSION citext"

  alter table("recipes") do
    remove :size
    modify :name, :citext
  end
end
```

**GOOD ✅**

Tell Ecto how to reverse each operation, or use `up` and `down`.

```elixir
def change do
  execute "CREATE EXTENSION citext", "DROP EXTENSION citext"

  alter table("recipes") do
    remove :size, :integer
    modify :name, :citext, from: :text
  end
end
```

---

### Unused config comment

This check is [optional](#optional-checks).

A [config comment](#assuring-safety) may be not needed anymore, because the migration was changed, or a newer version of Excellent Migrations knows that the operation is safe. Such a comment could hide a real danger later.

**BAD ❌**

```elixir
@disable_ddl_transaction true
@disable_migration_lock true

def change do
  # excellent_migrations:safety-assured-for-next-line index_not_concurrently
  create index("recipes", [:slug], concurrently: true)
end
```

**GOOD ✅**

```elixir
@disable_ddl_transaction true
@disable_migration_lock true

def change do
  create index("recipes", [:slug], concurrently: true)
end
```

---

## Assuring safety

To mark an operation in a migration as safe use config comment. It will be ignored during analysis.

There are two config comments available:

* `excellent_migrations:safety-assured-for-next-line <operation_type>`
* `excellent_migrations:safety-assured-for-this-file <operation_type>`

To mark many operation types, separate them with spaces or commas, or use many comments. A comment without a type does nothing. Unknown types are ignored with a warning, so if you want to write a reason, put it in a separate comment above the config comment.

Ignoring checks for given line:

```elixir
defmodule Cookbook.RemoveTypeFromRecipes do
  def change do
    alter table(:recipes) do
      # excellent_migrations:safety-assured-for-next-line column_removed
      remove(:type, :string)
    end
  end
end
```

For a pipeline spanning multiple lines, put the comment above its first line or directly above the
line with the dangerous call.

Ignoring checks for the whole file:

```elixir
defmodule Cookbook.RemoveTypeFromRecipes do
  # excellent_migrations:safety-assured-for-this-file column_removed

  def change do
    alter table(:recipes) do
      remove(:type, :string)
    end
  end
end
```

Possible operation types are:

* `check_constraint_added`
* `column_added_with_default`
* `column_reference_added`
* `column_removed`
* `column_renamed`
* `column_type_changed`
* `column_volatile_default`
* `config_comment_unused`
* `constraint_validated_in_same_migration`
* `generated_column_added`
* `index_concurrently_with_other_changes`
* `index_concurrently_without_disable_ddl_transaction`
* `index_concurrently_without_disable_migration_lock`
* `index_dropped`
* `index_not_concurrently`
* `json_column_added`
* `many_columns_index`
* `migration_not_reversible`
* `not_null_added`
* `operation_delete`
* `operation_insert`
* `operation_update`
* `query_while_table_locked`
* `raw_sql_executed`
* `required_column_added`
* `string_column_added`
* `table_dropped`
* `table_renamed`

## Disable checks

Ignore specific dangers for all migration checks with:

```elixir
config :excellent_migrations, skip_checks: [:raw_sql_executed, :not_null_added]
```

## Optional checks

Some checks are a matter of preference, so they are turned off by default. Turn them on with:

```elixir
config :excellent_migrations, enable_checks: [:config_comment_unused, :index_dropped, :migration_not_reversible, :string_column_added]
```

## Small tables

Many operations are dangerous only because they block a large table for a long time. In a small table they take milliseconds, so you can turn off warnings about them:

```elixir
config :excellent_migrations, small_tables: [:countries, "currencies"]
```

List a table only if both are true:

- **It's small now**, as a rule of thumb up to 10,000 rows. Adding an index to such a table or rewriting it takes tens of milliseconds.
- **It won't grow**, because its rows don't come from users or events, e.g. countries, currencies or roles.

Don't list a table that is small only because the application is new, e.g. `users` or `orders`. When it grows, dangers in it will still be hidden. Excellent Migrations can't warn you about it, because it doesn't connect to the database.

These dangers are not reported for them:

- `check_constraint_added`
- `column_added_with_default`
- `column_reference_added`
- `column_volatile_default`
- `generated_column_added`
- `index_dropped`
- `index_not_concurrently`

Other dangers don't depend on the size of a table, so they are still reported. For example, removing a column breaks running instances of the application also if there is only one row. So can changing its type or setting `NOT NULL`, if they save values that are not allowed anymore.

Tables are matched by name, no matter what `prefix` they have. Names that can't be read from the code, e.g. `table(@name)`, and raw SQL are checked as usual.

## Checking `down`

Rolling back is usually destructive, so function `down` is not checked by default, unless other code calls it. The same applies to the second argument of `execute(up, down)`. Turn it on with:

```elixir
config :excellent_migrations, check_down: true
```

## Database

Some operations are dangerous only in some databases or in their old versions. Excellent Migrations detects your database from the installed driver (`postgrex` or `myxql`) and assumes that its version is not older than:

- Postgres 11
- MySQL 8.0.12
- MariaDB 10.3.2

Set the database in config if:

- you use an older version
- you use MariaDB, because it has the same driver as MySQL
- you have both drivers installed, even if one of them only in some Mix environments, or none of them. Without config everything that is dangerous in any database is reported then

```elixir
config :excellent_migrations, database: [engine: :postgres, version: "10"]
```

The engine can be `:postgres`, `:mysql` or `:mariadb`. Both options can be skipped. The version can be e.g. `"11"`, `"8.0.12"` or the one reported by the database, e.g. `"16.4 (Debian 16.4-1)"` from `SHOW server_version` in Postgres. If its minor or patch part is omitted, the newest one is assumed.

Excellent Migrations also works with other databases, e.g. SQLite or SQL Server, because it only reads code of migrations. Don't set the engine then. Everything that is dangerous in Postgres, MySQL or MariaDB is reported, so turn off the checks that don't apply with [`skip_checks`](#disable-checks).

MariaDB 11.2+ allows writes during most changes that block them in older versions, e.g. changing the type of a column or adding a foreign key. They are still reported, because they take long in a large table.

It affects these checks:

- `column_added_with_default` is reported for older versions. In newer ones it's reported only for defaults that can't be read from the code, e.g. `default: @default`, because they may be volatile, and in MySQL also for maps and expressions in parentheses, e.g. `default: %{}`, because MySQL copies the table for them.
- [Postgres-specific checks](#checks) are not reported in MySQL and MariaDB. The only exception is an index on an expression in MySQL, e.g. `index("recipes", ["(lower(name))"])`, because adding it blocks writes. Columns that can't be read from the code, e.g. `index("recipes", @columns)`, may be expressions, so they are reported too.

## Migrations folders

By default, files from all folders named `migrations` and folders nested in them are checked. The
Credo check also includes folders with names ending with it, e.g. `data_migrations`. Folders `deps`,
`_build` and `node_modules` are skipped. Set `migrations_paths` to check only the folders you choose:

```elixir
config :excellent_migrations, migrations_paths: ["priv/repo/migrations", "priv/repo/tenant_migrations"]
```

It applies to the mix tasks and to the Credo check. In an umbrella
project `priv/repo/migrations` matches this folder in every app. Wildcards from
[`Path.wildcard/2`](https://hexdocs.pm/elixir/Path.html#wildcard/2) are supported too. If none of the folders exist, the mix tasks fail, so
in an umbrella project run them from the root folder. For Credo, remember to include the
folders in your `.credo.exs` file.

## Existing migrations

By default all migrations are checked, also the ones that were run in production long ago. Warnings about them don't help anymore, so you can skip them:

```elixir
# Skip migrations older than 90 days
config :excellent_migrations, skip_older_than_days: 90
```

You set it once, and it keeps working as time goes by. The age is taken from the timestamp in the name of the file.

**How many days?** More than your migrations usually need to get from a pull request to production. 90 is a good start. With a lower number, e.g. 30, a migration from a pull request that waited long can be skipped before anybody sees its warnings.

**How will I know about it?** Nothing is skipped until you set it. If dangers are found in migrations older than 30 days, mix tasks and the Credo check remind you about this option:

```
Dangerous migrations older than 30 days: 28. If they were already run, you can skip them
with `skip_older_than_days` in config: https://...
```

When it's set, mix tasks tell how many migrations were skipped. The Credo check skips them without a message.

### Skipping up to a chosen migration

You can also skip everything up to one migration, e.g. the last one created before you added this package. Set its timestamp:

```elixir
config :excellent_migrations, start_after: "20260601080000"
```

It doesn't change as time goes by, so migrations created later are always checked.

### Using both options

If you set both, the one that checks more migrations is used. For example, on 2 January 2027:

| `start_after` | `skip_older_than_days` | Checked migrations |
|---|---|---|
| not set | not set | All |
| not set | `90` | Since 4 October 2026 |
| `"20260601"` | not set | Since 1 June 2026 |
| `"20260601"` | `90` | Since 1 June 2026, because it's more than the last 90 days |
| `"20261220"` | `90` | Since 4 October 2026, because it's more than since 20 December |

### What is always checked

- **Files from option `--paths`**, no matter how old they are. For example, you can [check all files changed in a pull request](#github-actions).
- **Names without a date**, e.g. `1_create_recipes.exs`. Ecto accepts any number there, so their age is not known. Only `start_after` can skip them, because it compares numbers. It also skips files without a number, e.g. `helpers.exs`, because Ecto doesn't run them.

### New migrations with an old date

If you skip old migrations, a new one with an old date in its name is skipped too. To avoid it:

- Create migrations with `mix ecto.gen.migration`, and don't make up timestamps.
- If you come back to an old pull request, change the timestamp of its migration before you merge it.

## Similar tools & resources

* https://github.com/ankane/strong_migrations (Ruby)
* https://github.com/rrrene/credo (Elixir)
* https://ecto-sql.hexdocs.pm/safe_migrations.html – A guide in the documentation of Ecto
* https://github.com/fly-apps/safe-ecto-migrations – Special thanks for unsafe actions explanation and recipes.
* https://www.postgresql.org/docs/current/sql-altertable.html#Notes

## Contributing

Everyone is encouraged and welcome to help improve this project. Here are a few ways you can help:

- Give feedback – your opinion matters
- [Submit pull request](https://github.com/Artur-Sulej/excellent_migrations/pulls), see [CONTRIBUTING.md](https://github.com/Artur-Sulej/excellent_migrations/blob/master/CONTRIBUTING.md)
- [Suggest feature](https://github.com/Artur-Sulej/excellent_migrations/issues)
- [Report bug](https://github.com/Artur-Sulej/excellent_migrations/issues)
- Improve documentation

## Copyright and License

Copyright (c) 2021 Artur Sulej

This work is free. You can redistribute it and/or modify it under the terms of the MIT License. See
the [LICENSE.md](./LICENSE.md) file for more details.
