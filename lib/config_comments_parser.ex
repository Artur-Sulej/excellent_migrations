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

  defp get_safety_assured("safety-assured-for-this-file" <> types, line, place) do
    for type <- read_types(types, place), do: {type, {:all, line}}
  end

  defp get_safety_assured("safety-assured-for-next-line" <> types, line, place) do
    for type <- read_types(types, place), do: {type, line}
  end

  defp get_safety_assured(comment, _line, place) do
    warn("Unknown config comment in #{place}: #{String.trim(comment)}")
    []
  end

  # An unknown type is nil and it's not removed, because `DangersFilter` needs lines of all comments. A
  # comment above it applies to the line below both of them.
  defp read_types(string, place) do
    words = String.split(string, [" ", ",", "\t", "\r"], trim: true)
    types = Enum.map(words, &read_type/1)
    unknown = for {word, nil} <- Enum.zip(words, types), do: word

    if unknown != [] do
      names = Enum.join(unknown, ", ")
      warn("Unknown type in config comment in #{place}: #{names}#{build_suggestion(unknown)}")
    end

    types
  end

  defp read_type(word) do
    name = normalize(word)
    Enum.find(DangerExplanations.types(), &(Atom.to_string(&1) == name))
  end

  defp build_suggestion(unknown) do
    case for word <- unknown, similar = find_similar(word), uniq: true, do: similar do
      [] -> ""
      similar -> ". Did you mean #{Enum.join(similar, ", ")}?"
    end
  end

  # A typo in one letter gives more than 0.9. With a lower limit `table_removed` gives `table_renamed`.
  defp find_similar(word) do
    name = word |> normalize() |> String.downcase()
    similarity = &String.bag_distance(name, Atom.to_string(&1))
    type = Enum.max_by(DangerExplanations.types(), similarity)
    if similarity.(type) > 0.85, do: type
  end

  # `Logger` prints to standard output, which breaks e.g. `mix credo --format json`
  defp warn(message), do: IO.puts(:stderr, "[warning] #{message}")

  defp normalize(word), do: String.replace(word, "-", "_")
end
