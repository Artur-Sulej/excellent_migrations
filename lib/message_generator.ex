defmodule ExcellentMigrations.MessageGenerator do
  @moduledoc false

  # Links lead to README of the used version, so that they don't break when README changes.
  @readme_url "https://github.com/Artur-Sulej/excellent_migrations/blob/v#{Mix.Project.config()[:version]}/README.md"

  @readme_sections %{
    check_constraint_added: "adding-a-check-constraint",
    column_added_with_default: "adding-a-column-with-a-default-value",
    column_reference_added: "adding-a-reference-or-foreign-key",
    column_removed: "removing-a-column",
    column_renamed: "renaming-a-column",
    column_type_changed: "changing-the-type-of-a-column",
    column_volatile_default: "column-with-volatile-default",
    generated_column_added: "adding-a-generated-column",
    index_concurrently_without_disable_ddl_transaction:
      "adding-an-index-concurrently-without-disabling-lock-or-transaction",
    index_concurrently_without_disable_migration_lock:
      "adding-an-index-concurrently-without-disabling-lock-or-transaction",
    index_dropped: "dropping-an-index",
    index_not_concurrently: "adding-an-index-non-concurrently",
    json_column_added: "adding-a-json-column",
    many_columns_index: "keeping-non-unique-indexes-to-three-columns-or-less",
    migration_not_reversible: "irreversible-migration",
    not_null_added: "setting-not-null-on-an-existing-column",
    operation_delete: "backfilling-data",
    operation_insert: "backfilling-data",
    operation_update: "backfilling-data",
    raw_sql_executed: "executing-sql-directly",
    string_column_added: "adding-a-string-column",
    table_dropped: "dropping-a-table",
    table_renamed: "renaming-a-table"
  }

  # Prints all dangers at once, because `Logger` drops messages above 500 per second
  def print_report(dangers, level) do
    report = build_report(dangers, level)

    # A quiet shell, e.g. with `MIX_QUIET=1`, prints only errors. Without the report it wouldn't be
    # known why the task failed.
    case Mix.shell() do
      Mix.Shell.Quiet -> Mix.shell().error(report)
      shell -> shell.info(report)
    end
  end

  def build_report(dangers, level) do
    files = dangers |> Enum.uniq_by(& &1.path) |> length()

    [
      Enum.map(dangers, &["[", level, "] ", build_message(&1), "\n"]),
      "\nPotentially dangerous operations: #{length(dangers)}, files: #{files}"
    ]
  end

  def build_message(%{type: type, path: path, line: line}) do
    "#{build_message(type)} in #{path}:#{line}\n  #{build_link(type)}"
  end

  def build_message(type) do
    type
    |> Atom.to_string()
    |> String.replace("_", " ")
    |> String.capitalize()
  end

  defp build_link(type) do
    "#{@readme_url}##{Map.fetch!(@readme_sections, type)}"
  end
end
