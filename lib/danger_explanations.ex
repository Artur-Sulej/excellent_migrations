defmodule ExcellentMigrations.DangerExplanations do
  @moduledoc false

  # Short versions of README sections. They tell why an operation is dangerous and how to fix it.
  # If the fix needs many deployments, it has to be said, because it can't be done in one migration.

  @default_fix "Add the column without `default` and `null: false`, and set the default in the next " <>
                 "migration. Then backfill existing rows."

  @backfill_reason "Changed rows are locked until the query ends, and in Postgres until the whole " <>
                     "migration ends. If the migration also alters a table, Postgres locks the " <>
                     "whole table for that time."

  @backfill_fix "Change data in a separate migration with `@disable_ddl_transaction true`, in small " <>
                  "batches. Make sure that it can be run again, because after an error the finished " <>
                  "batches are not rolled back."

  @no_fix_in_mysql "In MySQL and MariaDB, do it when there is little traffic."

  @explanations %{
    check_constraint_added: %{
      why:
        "It blocks writes to the table, and in Postgres reads too, while every row is checked.",
      fix:
        "In Postgres, first correct rows that break the constraint. Then add it with " <>
          "`validate: false`, and run `ALTER TABLE ... VALIDATE CONSTRAINT ...` in a separate " <>
          "migration. Exclusion constraints can't be added this way, and neither can any constraint in " <>
          "MySQL and MariaDB. Add them when there is little traffic.",
      section: "adding-a-check-constraint"
    },
    column_added_with_default: %{
      why:
        "In older databases, and for some defaults in newer ones, the whole table is rewritten. In " <>
          "Postgres it blocks reads and writes. In MySQL it blocks writes if the default is an " <>
          "expression or a map.",
      fix: @default_fix,
      section: "adding-a-column-with-a-default-value"
    },
    column_reference_added: %{
      why: "It blocks writes to both tables. In Postgres it can block reads too.",
      fix:
        "In Postgres, use `references(..., validate: false)`. Then run " <>
          "`ALTER TABLE ... VALIDATE CONSTRAINT ...` in a separate migration. " <>
          @no_fix_in_mysql,
      section: "adding-a-reference-or-foreign-key"
    },
    column_removed: %{
      why:
        "Queries fail in running instances of the application if their Ecto schema still has this " <>
          "column.",
      fix:
        "It takes two deployments. In the first one remove the column from the code, also from the " <>
          "Ecto schema. In the second one remove it from the database. If the column is `NOT NULL` " <>
          "without a default, allow `NULL` in it before the first deployment. Otherwise saving new " <>
          "rows fails.",
      section: "removing-a-column"
    },
    column_renamed: %{
      why: "Queries fail in running instances of the application that use the old name.",
      fix:
        "Don't rename the column. Rename only the field in the Ecto schema and add " <>
          "`source: :old_name` to it. Renaming the column itself takes several deployments.",
      section: "renaming-a-column"
    },
    column_type_changed: %{
      why:
        "The whole table may be rewritten. It blocks writes, and in Postgres reads too. Some changes " <>
          "are safe, e.g. from varchar to text in Postgres.",
      fix:
        "If the type stays the same, e.g. you only set a default, add it as `from: :old_type`. Then " <>
          "it's not reported. If the change is not safe, it takes several deployments: add a new column, write to both, " <>
          "backfill it, read from the new one, and then remove the old one.",
      section: "changing-the-type-of-a-column"
    },
    column_volatile_default: %{
      why:
        "The default can be different for each row, so the whole table is rewritten. It blocks " <>
          "writes, and in Postgres reads too. Columns `:serial` and `:bigserial` also have such a " <>
          "default.",
      fix: @default_fix,
      section: "column-with-volatile-default"
    },
    config_comment_unused: %{
      why:
        "The comment has a type that hides nothing here, because the operation is not reported " <>
          "anymore. It could hide a real danger if the migration is changed.",
      fix: "Remove the comment. If it has many types, remove only the unnecessary ones.",
      section: "unused-config-comment"
    },
    constraint_validated_in_same_migration: %{
      why:
        "A change earlier in this migration, e.g. adding a column or a constraint, locks its table until " <>
          "the whole migration ends. It blocks writes, and usually reads too, while every row is checked.",
      fix:
        "Move `ALTER TABLE ... VALIDATE CONSTRAINT ...` to a separate migration. Both can be in the " <>
          "same deployment.",
      section: "adding-a-check-constraint"
    },
    generated_column_added: %{
      why:
        "The value is saved in every row, so the whole table is rewritten. It blocks writes, and in " <>
          "Postgres reads too.",
      fix:
        "Use a virtual generated column (Postgres 18+, MySQL and MariaDB). Otherwise add a regular " <>
          "column, write to it in code or in a trigger, and backfill existing rows.",
      section: "adding-a-generated-column"
    },
    index_concurrently_with_other_changes: %{
      why:
        "The migration runs without a transaction, so if any operation fails, the ones before it are " <>
          "not rolled back. Then running the migration again fails too, because they are already done.",
      fix:
        "Move other changes to a separate migration, or use only ones that can be run again, e.g. " <>
          "`add_if_not_exists`. Don't use `create_if_not_exists` for the concurrent index itself. If " <>
          "creating it fails, it stays invalid, and running the migration again would skip it.",
      section: "adding-an-index-concurrently-with-other-changes"
    },
    index_concurrently_without_disable_ddl_transaction: %{
      why:
        "An index can't be created or dropped concurrently in a transaction, so the migration fails.",
      fix: "Add `@disable_ddl_transaction true` to the migration.",
      section: "adding-an-index-concurrently-without-disabling-lock-or-transaction"
    },
    index_concurrently_without_disable_migration_lock: %{
      why:
        "Ecto keeps its migration lock in an open transaction. A concurrent index waits for the end of this " <>
          "transaction, so the migration hangs.",
      fix:
        "Add `@disable_migration_lock true` to the migration. It's not needed if your repo uses " <>
          "`migration_lock: :pg_advisory_lock`.",
      section: "adding-an-index-concurrently-without-disabling-lock-or-transaction"
    },
    index_dropped: %{
      why: "Queries that rely on this index become slow.",
      fix:
        "Check that nothing needs it. If another index replaces it, create the new one first, and " <>
          "drop the old one in a separate migration.",
      section: "dropping-an-index"
    },
    index_not_concurrently: %{
      why:
        "It blocks writes to the table until it's done. In MySQL it's reported only for indexes on " <>
          "expressions.",
      fix:
        "In Postgres, use `concurrently: true` in a separate migration with " <>
          "`@disable_ddl_transaction true` and `@disable_migration_lock true`. In MySQL, do it when " <>
          "there is little traffic.",
      section: "adding-an-index-non-concurrently"
    },
    json_column_added: %{
      why:
        "In Postgres, type `json` has no equality operator, so queries with `SELECT DISTINCT` can fail.",
      fix: "Use `:jsonb`.",
      section: "adding-a-json-column"
    },
    many_columns_index: %{
      why: "A non-unique index with more than three columns rarely improves performance.",
      fix: "Index only columns that narrow down the results the most.",
      section: "keeping-non-unique-indexes-to-three-columns-or-less"
    },
    migration_not_reversible: %{
      why: "Ecto doesn't know how to reverse it, so `mix ecto.rollback` fails.",
      fix:
        "Tell Ecto how to reverse it, e.g. `execute(up, down)`, `remove(:name, :type)` or " <>
          "`modify(:name, :type, from: :old_type)`. You can also use functions `up` and `down`.",
      section: "irreversible-migration"
    },
    not_null_added: %{
      why:
        "In Postgres it blocks reads and writes while every row is checked. It fails if any row has " <>
          "`NULL`.",
      fix:
        "First make sure that the code doesn't save `NULL`, and backfill existing rows. Then, in " <>
          "Postgres, add a check constraint `... IS NOT NULL` with `validate: false`, and validate " <>
          "it in a separate migration.",
      section: "setting-not-null-on-an-existing-column"
    },
    operation_delete: %{why: @backfill_reason, fix: @backfill_fix, section: "backfilling-data"},
    operation_insert: %{
      why:
        "If the migration also alters a table, Postgres locks the whole table until all rows are " <>
          "inserted.",
      fix:
        "Insert rows in a separate migration. If there are many, use `@disable_ddl_transaction true` " <>
          "and small batches. Make sure that it can be run again, e.g. with a unique index and " <>
          "`on_conflict: :nothing`, because after an error the finished batches are not rolled back.",
      section: "backfilling-data"
    },
    operation_update: %{why: @backfill_reason, fix: @backfill_fix, section: "backfilling-data"},
    query_while_table_locked: %{
      why:
        "A change earlier in this migration, e.g. adding a column, locks its table until the whole " <>
          "migration ends. If this query is slow, reads and writes of that table are blocked for that " <>
          "time.",
      fix: "Read the data in a separate migration, or before the table is changed.",
      section: "backfilling-data"
    },
    raw_sql_executed: %{
      why: "SQL is not analyzed, so it's not known if it's safe.",
      fix:
        "If Ecto has a function for it, use it, because then it's analyzed. Otherwise check that it " <>
          "doesn't block or rewrite a large table, and that running instances of the application " <>
          "still work after it.",
      section: "executing-sql-directly"
    },
    required_column_added: %{
      why:
        "Existing rows have no value for it. If there are any, the migration fails, or MySQL and MariaDB " <>
          "fill them with e.g. `0` or `''`. Until the new code is deployed, saving new rows fails too.",
      fix:
        "If one value fits all existing rows, set it as `default`. Otherwise add the column without " <>
          "`null: false`, save it in the code, and backfill existing rows. Then set `NOT NULL` in " <>
          "another migration. In `timestamps` you can use `null: true` too.",
      section: "adding-a-required-column-without-a-default"
    },
    string_column_added: %{
      why:
        "In Postgres, `:string` is not faster than `:text`, but saving more than 255 characters fails.",
      fix: "Use `:text`, or set the limit with `size` if you need it.",
      section: "adding-a-string-column"
    },
    table_dropped: %{
      why:
        "Queries fail in running instances of the application that still use this table. A rollback " <>
          "doesn't restore the data.",
      fix:
        "It takes two deployments. In the first one remove everything that uses the table from the " <>
          "code. In the second one drop the table. Make a backup if you may need the data.",
      section: "dropping-a-table"
    },
    table_renamed: %{
      why: "Queries fail in running instances of the application that use the old name.",
      fix:
        "Don't rename the table. Rename only the module with the Ecto schema, and leave " <>
          "`schema \"old_name\"` in it. Renaming the table itself takes several deployments.",
      section: "renaming-a-table"
    }
  }

  def fetch!(danger_type), do: Map.fetch!(@explanations, danger_type)

  def types, do: Map.keys(@explanations)
end
