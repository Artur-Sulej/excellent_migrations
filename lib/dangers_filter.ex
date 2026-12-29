defmodule ExcellentMigrations.DangersFilter do
  @moduledoc false

  # Safety assured in config comments is a list of types with a line of the comment, or with
  # `{:all, line}` if the comment applies to the whole file.

  # A danger in a multi-line pipeline is reported in the line of the dangerous call. `start_lines`
  # maps it to the first line of the pipeline, so that a comment above the pipeline works too.
  def filter_dangers(dangers, safety_assured, skipped_types, start_lines \\ %{}) do
    comments = add_next_lines(safety_assured)

    Enum.reject(dangers, fn {type, _line} = danger ->
      type in skipped_types or Enum.any?(comments, &hides?(&1, danger, start_lines))
    end)
  end

  # Finds comments with a type that doesn't hide any danger. An unknown type is nil, and there is a
  # separate warning about it.
  def find_unused_comments(dangers, safety_assured, start_lines) do
    unused =
      for {type, line, _next_line} = comment <- add_next_lines(safety_assured),
          type not in [nil, :config_comment_unused],
          not Enum.any?(dangers, &hides?(comment, &1, start_lines)),
          do: {:config_comment_unused, line}

    Enum.uniq(unused)
  end

  defp hides?({type, _, next_line}, {danger_type, line}, start_lines),
    do: type == danger_type and next_line in [:all, line, Map.get(start_lines, line)]

  # Comments one below another apply to the line below all of them
  defp add_next_lines(safety_assured) do
    lines = MapSet.new(safety_assured, fn {_type, line} -> line end)

    for {type, line} <- safety_assured do
      case line do
        {:all, line} -> {type, line, :all}
        line -> {type, line, find_next_line(line + 1, lines)}
      end
    end
  end

  defp find_next_line(line, lines),
    do: if(line in lines, do: find_next_line(line + 1, lines), else: line)
end
