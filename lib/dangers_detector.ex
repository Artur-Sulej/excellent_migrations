defmodule ExcellentMigrations.DangersDetector do
  @moduledoc """
  This module finds potentially dangerous or destructive database operations in a given
  migration AST.
  """

  alias ExcellentMigrations.{
    AstNormalizer,
    AstParser,
    AstParserFullDetections,
    ConfigCommentsParser,
    DatabaseConfig,
    DangersFilter,
    PipelinesParser,
    ReversibilityParser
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
          | :index_dropped
          | :index_not_concurrently
          | :json_column_added
          | :many_columns_index
          | :migration_not_reversible
          | :not_null_added
          | :operation_delete
          | :operation_insert
          | :operation_update
          | :raw_sql_executed
          | :string_column_added
          | :table_dropped
          | :table_renamed

  @type line :: integer

  # Reported only if they are listed in `enable_checks`
  @optional_types [:index_dropped, :migration_not_reversible, :string_column_added]

  @doc """
  Traverses `ast` and finds potentially dangerous database operations. Returns keyword list
  containing danger types and lines where they were detected.
  ## Parameters
    * `ast` is a structure that represents AST of database migration.
      It can be obtained e.g. via `Code.string_to_quoted!/1`.
    * `opts` is an optional keyword list. It overrides application env of `:excellent_migrations`.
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
    config = :excellent_migrations |> Application.get_all_env() |> Keyword.merge(opts)

    parsed_dangers =
      ast
      |> AstNormalizer.expand_pipes()
      |> AstNormalizer.read_concatenated_lists()
      |> parse_dangers(config)
      |> DatabaseConfig.reject_safe_operations(config[:database])

    parsed_safety_assured = ConfigCommentsParser.parse(source_code)
    skipped_types = Keyword.get(config, :skip_checks, []) ++ disabled_optional_types(config)
    start_lines = PipelinesParser.parse(source_code)

    DangersFilter.filter_dangers(
      parsed_dangers,
      parsed_safety_assured,
      skipped_types,
      start_lines
    )
  end

  defp parse_dangers(ast, config) do
    {ast_without_down, down} = AstNormalizer.split_down(ast)

    dangers_in_file =
      if config[:check_down] do
        # Parsed separately, because e.g. a table created in `down` is not new in `up`
        AstParser.parse(ast_without_down) ++
          AstParser.parse(down) ++ AstParserFullDetections.parse(ast)
      else
        AstParser.parse(ast_without_down) ++ AstParserFullDetections.parse(ast_without_down)
      end

    dangers_in_file ++ ReversibilityParser.parse(ast)
  end

  defp disabled_optional_types(config) do
    enabled_types = Keyword.get(config, :enable_checks, [])

    case enabled_types -- @optional_types do
      [] ->
        @optional_types -- enabled_types

      unknown_types ->
        raise ArgumentError,
              "unknown :enable_checks in :excellent_migrations config: #{inspect(unknown_types)}, " <>
                "expected some of: #{inspect(@optional_types)}"
    end
  end
end
