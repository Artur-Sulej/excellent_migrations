defmodule ExcellentMigrations.SqlParser do
  @moduledoc false

  # They return the same value for all rows, so Postgres doesn't have to rewrite the table. None of
  # them is volatile in `pg_proc` of Postgres 11-18 (`timezone` has such a variant only for `timetz`).
  @stable_functions ~w(
    abs age btrim cast ceil ceiling coalesce concat concat_ws current_time current_timestamp date
    date_part date_trunc decode encode extract floor format greatest initcap json_array
    json_build_array json_build_object json_object jsonb_build_array jsonb_build_object least left
    length localtime localtimestamp lower lpad make_date make_interval md5 now nullif repeat replace
    reverse right round rpad sha256 statement_timestamp string_to_array substring timezone to_char
    to_date to_json to_jsonb to_timestamp transaction_timestamp trim trunc upper
  )

  # Types with a length or a precision, e.g. `'a'::varchar(10)`, look like functions
  @types ~w(
    bit char character decimal float interval numeric time timestamp timestamptz timetz varbit
    varchar varying
  )

  @not_volatile @stable_functions ++ @types

  # Other functions that only read data
  @reading_functions ~w(
    array_agg array_length avg bool_and bool_or char_length count current_database current_schema
    current_setting database dense_rank generate_series json_agg jsonb_agg jsonb_array_elements
    jsonb_array_length jsonb_object_keys jsonb_typeof lag lead max min obj_description
    pg_get_constraintdef pg_get_indexdef pg_relation_size pg_table_is_visible
    pg_total_relation_size rank regexp_replace row_number row_to_json split_part string_agg sum
    to_regclass to_regtype unnest version
  )

  # Words that can be followed by a parenthesis, so they look like functions
  @keywords ~w(
    all and any array as between by case distinct else except exists filter from having in intersect
    is join lateral like limit not offset on or over select some then union using values when where
  )

  @read_only @not_volatile ++ @reading_functions ++ @keywords

  @name ~S/(?:[\w.]|"[^"]+")+/

  # They don't block reads or writes, also in a large table
  @safe_statements [
    ~r/^alter table (if exists )?(only )?#{@name} validate constraint #{@name}$/i,
    ~r/^comment on /i,
    ~r/^create (extension|schema|type) /i,
    ~r/^(reset|set( local| session)?) (\w+_timeout|time ?zone|(maintenance_)?work_mem)\b[^,(]*$/i
  ]

  # An expression in parentheses, e.g. `(lower(name))`
  def expression?(sql), do: sql |> String.trim_leading() |> String.starts_with?("(")

  # Tells if SQL can return a different value for each row
  def volatile?(sql) do
    sql_without_strings = remove_strings(sql)

    cond do
      time_in_other_zone?(sql_without_strings) ->
        true

      not String.contains?(sql, "(") ->
        false

      # It's not known where strings end, or a name of a function is hard to recognize
      String.contains?(sql, "\\") or String.contains?(sql_without_strings, ["--", "/*", "$"]) ->
        true

      true ->
        sql_without_strings |> function_names() |> Enum.any?(&(&1 not in @not_volatile))
    end
  end

  # Tells if SQL given as AST only reads data or is one of a few other safe operations
  def safe?(ast) do
    case read(ast) do
      {:ok, sql} ->
        sql_without_strings = remove_strings(sql)

        not String.contains?(sql, "\\") and not unclear?(sql_without_strings) and
          sql_without_strings |> statements() |> Enum.all?(&safe_statement?/1)

      :unknown ->
        false
    end
  end

  # Returns text of SQL given as AST. Interpolated code, e.g. a name of a table, is replaced with a word.
  def read(sql) when is_binary(sql), do: {:ok, sql}

  def read({:<<>>, _, parts}),
    do: {:ok, Enum.map_join(parts, &if(is_binary(&1), do: &1, else: "interpolated"))}

  def read({sigil, _, [sql, _modifiers]}) when sigil in [:sigil_s, :sigil_S], do: read(sql)

  def read({:<>, _, [left, right]}) do
    with {:ok, left} <- read(left), {:ok, right} <- read(right), do: {:ok, left <> right}
  end

  def read(_), do: :unknown

  defp statements(sql) do
    sql
    |> String.split(";")
    |> Enum.map(&(&1 |> String.split() |> Enum.join(" ")))
    |> Enum.reject(&(&1 == ""))
  end

  defp safe_statement?(statement),
    do: select?(statement) or Enum.any?(@safe_statements, &Regex.match?(&1, statement))

  defp select?(statement) do
    Regex.match?(~r/^select\b/i, statement) and
      not Regex.match?(~r/\binto\b|\bfor\s+(no|key|update|share)\b|\block\s+in\b/i, statement) and
      statement |> function_names() |> Enum.all?(&(&1 in @read_only))
  end

  # A string with an apostrophe, e.g. `'it''s'`, is treated as two strings. SQL may have megabytes of
  # data, so the regex has to be simple.
  defp remove_strings(sql), do: String.replace(sql, ~r/'[^']*'/, "''")

  # It's not known where strings end, or a name of a function is hard to recognize
  defp unclear?(sql_without_strings),
    do: Regex.match?(~r{--|/\*|\$\w*\$}, sql_without_strings)

  # `time with time zone` in another time zone is the only volatile variant of a stable function
  defp time_in_other_zone?(sql) do
    Regex.match?(~r/\b(timetz|current_time|time(\s*\(\d+\))?\s+with\s+time\s+zone)\b/i, sql) and
      Regex.match?(~r/\btimezone\s*\(|\bat\s+time\s+zone\b/i, sql)
  end

  # It looks only at beginnings of words, because otherwise a very long word takes minutes
  defp function_names(sql) do
    for [name] <- Regex.scan(~r/(?<![\w."])([\w."]+)\s*\(/u, sql, capture: :all_but_first) do
      name |> String.downcase() |> String.replace_prefix("pg_catalog.", "")
    end
  end
end
