defmodule ExcellentMigrations.DangersDetector do
  @moduledoc """
  This module finds potentially dangerous or destructive database operations in a given
  migration AST.
  """

  alias ExcellentMigrations.{
    AstParser,
    AstParserFullDetections,
    ConfigCommentsParser,
    DatabaseConfig,
    DangersFilter,
    PipelinesParser
  }

  @type ast :: list | tuple | atom | String.t()

  @type danger_type ::
          :check_constraint_added
          | :column_added_with_default
          | :column_reference_added
          | :column_removed
          | :column_renamed
          | :column_type_changed
          | :column_volatile_default
          | :generated_column_added
          | :index_concurrently_without_disable_ddl_transaction
          | :index_concurrently_without_disable_migration_lock
          | :index_not_concurrently
          | :json_column_added
          | :many_columns_index
          | :not_null_added
          | :operation_delete
          | :operation_insert
          | :operation_update
          | :raw_sql_executed
          | :table_dropped
          | :table_renamed

  @type line :: integer

  @doc """
  Traverses `ast` and finds potentially dangerous database operations. Returns keyword list
  containing danger types and lines where they were detected.
  ## Parameters
    * `ast` is a structure that represents AST of database migration.
      It can be obtained e.g. via `Code.string_to_quoted!/1`.
    * `opts` is an optional keyword list. The `:database` option overrides the application
      database configuration.
  ## Examples
          iex> source_code = \"""
          ...>   alter table("dumplings") do
          ...>     remove(:taste, :string)
          ...>     remove(:stuffing, :string)
          ...>   end
          ...> \"""
          iex> ast = Code.string_to_quoted!(source_code)
          {:ok,
          {:alter, [line: 1],
          [
            {:table, [line: 1], ["dumplings"]},
            [
              do: {:__block__, [],
               [
                 {:remove, [line: 2], [:taste, :string]},
                 {:remove, [line: 3], [:stuffing, :string]}
               ]}
            ]
          ]}}

          iex> ExcellentMigrations.DangersDetector.detect_dangers(ast, source_code)
          [column_removed: 2, column_removed: 3]
  """
  @spec detect_dangers(ast, String.t(), keyword) :: [{danger_type, line}]
  def detect_dangers(ast, source_code, opts \\ []) do
    database =
      Keyword.get_lazy(opts, :database, fn ->
        Application.get_env(:excellent_migrations, :database)
      end)

    ast = expand_pipes(ast)

    parsed_dangers =
      [
        AstParser.parse(ast),
        AstParserFullDetections.parse(ast)
      ]
      |> Enum.concat()
      |> DatabaseConfig.reject_safe_operations(database)

    parsed_safety_assured = ConfigCommentsParser.parse(source_code)
    skipped_types = Application.get_env(:excellent_migrations, :skip_checks, [])
    start_lines = PipelinesParser.parse(source_code)

    DangersFilter.filter_dangers(
      parsed_dangers,
      parsed_safety_assured,
      skipped_types,
      start_lines
    )
  end

  # Rewrites `a |> b(c)` as `b(a, c)`, so that the parsers have only one form to match.
  # `Macro.pipe/3` is not used, because it raises on targets that are not calls, e.g. `a |> 1`.
  defp expand_pipes(ast) do
    Macro.postwalk(ast, fn
      {:|>, _, [left, {fun, meta, args}]} when is_list(args) -> {fun, meta, [left | args]}
      {:|>, _, [left, {fun, meta, context}]} when is_atom(context) -> {fun, meta, [left]}
      code_part -> code_part
    end)
  end
end
