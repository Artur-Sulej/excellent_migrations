defmodule ExcellentMigrations.ConfigCommentsParser do
  @moduledoc false
  alias ExcellentMigrations.DangerExplanations

  # `path` is used only in warnings
  def parse(source_code, path \\ nil) do
    source_code
    |> String.split("\n")
    |> Enum.with_index(1)
    |> Enum.flat_map(fn {content, line} ->
      place = if path, do: "#{path}:#{line}", else: "line #{line}"

      case Regex.run(~r/#\s*excellent_migrations\s*:\s*(.*)/, content) do
        [_, comment] -> get_safety_assured(comment, line, place)
        nil -> []
      end
    end)
  end

  defp get_safety_assured("safety-assured-for-this-file" <> types, _line, place) do
    for type <- read_types(types, place), do: {type, :all}
  end

  defp get_safety_assured("safety-assured-for-next-line" <> types, line, place) do
    for type <- read_types(types, place), do: {type, line}
  end

  defp get_safety_assured(comment, _line, place) do
    warn("Unknown config comment in #{place}: #{String.trim(comment)}")
    []
  end

  defp read_types(string, place) do
    types =
      string |> String.split([" ", ",", "\t", "\r"], trim: true) |> Enum.map(&prepare_type/1)

    unknown = Enum.reject(types, &(&1 in DangerExplanations.types()))

    if unknown != [] do
      warn("Unknown type in config comment in #{place}: #{Enum.join(unknown, ", ")}")
    end

    types
  end

  # `Logger` prints to standard output, which breaks e.g. `mix credo --format json`
  defp warn(message), do: IO.puts(:stderr, "[warning] #{message}")

  defp prepare_type(string) do
    string
    |> String.replace("-", "_")
    |> String.to_atom()
  end
end
