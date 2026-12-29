defmodule ExcellentMigrations.ConfigCommentsParser do
  @moduledoc false
  require Logger

  def parse(source_code) do
    source_code
    |> String.split("\n")
    |> Enum.with_index(1)
    |> Enum.flat_map(fn {content, line} ->
      case Regex.run(~r/#\s*excellent_migrations\s*:\s*(.*)/, content) do
        [_, comment] -> get_safety_assured({comment, line})
        nil -> []
      end
    end)
  end

  defp get_safety_assured({"safety-assured-for-this-file" <> types, _line}) do
    build_safe_types(types, :all)
  end

  defp get_safety_assured({"safety-assured-for-next-line" <> types, line}) do
    build_safe_types(types, line)
  end

  defp get_safety_assured({comment, line}) do
    Logger.warning("Unknown config comment in line #{line}: #{String.trim(comment)}")
    []
  end

  defp build_safe_types(types, line) do
    types
    |> String.split([" ", ",", "\t", "\r"], trim: true)
    |> Enum.map(&{prepare_type(&1), line})
  end

  defp prepare_type(string) do
    string
    |> String.replace("-", "_")
    |> String.to_atom()
  end
end
