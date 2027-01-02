defmodule ExcellentMigrations.DangersDetector do
  @moduledoc """
  This module finds potentially dangerous or destructive database operations in a given
  migration AST.
  """

  alias ExcellentMigrations.{
    AstNormalizer,
    AstParser,
    ConfigCommentsParser,
    DatabaseConfig,
    DangersFilter,
    IndexParser,
    PipelinesParser,
    ReversibilityParser,
    SmallTables,
    TransactionParser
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
          | :config_comment_unused
          | :constraint_validated_in_same_migration
          | :generated_column_added
          | :index_concurrently_with_other_changes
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
          | :query_while_table_locked
          | :raw_sql_executed
          | :required_column_added
          | :string_column_added
          | :table_dropped
          | :table_renamed

  @type line :: integer

  # Reported only if they are listed in `enable_checks`
  @optional_types [
    :config_comment_unused,
    :index_dropped,
    :migration_not_reversible,
    :string_column_added
  ]

  @doc """
  Traverses `ast` and finds potentially dangerous database operations. Returns keyword list
  containing danger types and lines where they were detected.
  ## Parameters
    * `ast` is a structure that represents AST of database migration.
      It can be obtained e.g. via `Code.string_to_quoted!/1`.
    * `source_code` is source code of the same migration. Config comments are read from it.
    * `opts` is an optional keyword list. It overrides application env of `:excellent_migrations`.
      Used options are `:check_down`, `:database`, `:enable_checks`, `:skip_checks` and
      `:small_tables`. There is also `:path` of the migration, used only in warnings about config
      comments.
  ## Examples
      iex> source_code = \"""
      ...> alter table("dumplings") do
      ...>   remove(:taste, :string)
      ...>   # excellent_migrations:safety-assured-for-next-line column_removed
      ...>   remove(:stuffing, :string)
      ...>   add(:dough, :uuid, default: fragment("gen_random_uuid()"))
      ...> end
      ...> \"""
      iex> ast = Code.string_to_quoted!(source_code)
      iex> ExcellentMigrations.DangersDetector.detect_dangers(ast, source_code)
      [column_removed: 2, column_volatile_default: 5]
  """
  @spec detect_dangers(ast, String.t(), keyword) :: [{danger_type, line}]
  def detect_dangers(ast, source_code, opts \\ []) do
    config = :excellent_migrations |> Application.get_all_env() |> Keyword.merge(opts)

    skipped_types = Keyword.get(config, :skip_checks, []) ++ disabled_optional_types(config)

    ast =
      ast
      |> AstNormalizer.remove_module_name()
      |> AstNormalizer.expand_pipes()
      |> AstNormalizer.read_values()

    parsed_dangers = parse_dangers(ast, config)

    parsed_safety_assured = ConfigCommentsParser.parse(source_code, config[:path])
    start_lines = start_lines(source_code, parsed_safety_assured)

    # Skipped types and `down` are checked too, so that turning them off doesn't make their comments
    # unused
    unused_comments =
      if check_enabled?(config, :config_comment_unused) do
        dangers = parsed_dangers ++ parse_dangers(ast, Keyword.put(config, :check_down, true))
        DangersFilter.find_unused_comments(dangers, parsed_safety_assured, start_lines)
      else
        []
      end

    DangersFilter.filter_dangers(
      parsed_dangers ++ unused_comments,
      parsed_safety_assured,
      skipped_types,
      start_lines
    )
  end

  defp parse_dangers(ast, config) do
    checked_ast = if config[:check_down], do: ast, else: AstNormalizer.remove_down(ast)

    checked_ast =
      checked_ast |> AstNormalizer.assume_dropped_tables() |> IndexParser.assume_created()

    small_tables = SmallTables.read(config[:small_tables])

    check_reversibility? =
      check_enabled?(config, :migration_not_reversible) or
        check_enabled?(config, :config_comment_unused)

    dangers =
      AstParser.parse(checked_ast, small_tables) ++
        IndexParser.parse_migration(checked_ast) ++
        TransactionParser.parse(checked_ast) ++
        if(check_reversibility?, do: ReversibilityParser.parse(ast), else: [])

    DatabaseConfig.reject_safe_operations(dangers, config[:database])
  end

  defp check_enabled?(config, type), do: type in Keyword.get(config, :enable_checks, [])

  # They are needed only for comments that apply to the next line
  defp start_lines(source_code, safety_assured) do
    if Enum.any?(safety_assured, fn {_type, line} -> is_integer(line) end),
      do: PipelinesParser.parse(source_code),
      else: %{}
  end

  defp disabled_optional_types(config) do
    enabled_types = Keyword.get(config, :enable_checks, [])

    if is_list(enabled_types) and Enum.all?(enabled_types, &(&1 in @optional_types)) do
      @optional_types -- enabled_types
    else
      raise ArgumentError, """
      invalid :enable_checks in :excellent_migrations config: #{inspect(enabled_types)}

      Expected a list with some of: #{inspect(@optional_types)}
      """
    end
  end
end
