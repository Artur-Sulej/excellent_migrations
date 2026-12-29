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

  # An expression in parentheses, e.g. `(lower(name))`
  def expression?(sql), do: sql |> String.trim_leading() |> String.starts_with?("(")

  # Tells if SQL can return a different value for each row
  def volatile?(sql) do
    sql_without_strings = String.replace(sql, ~r/'(?:[^']|'')*'/, "''")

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

  # `time with time zone` in another time zone is the only volatile variant of a stable function
  defp time_in_other_zone?(sql) do
    Regex.match?(~r/\b(timetz|current_time|time(\s*\(\d+\))?\s+with\s+time\s+zone)\b/i, sql) and
      Regex.match?(~r/\btimezone\s*\(|\bat\s+time\s+zone\b/i, sql)
  end

  defp function_names(sql) do
    for [name] <- Regex.scan(~r/([\w."]+)\s*\(/u, sql, capture: :all_but_first) do
      name |> String.downcase() |> String.replace_prefix("pg_catalog.", "")
    end
  end
end
