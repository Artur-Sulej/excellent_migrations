defmodule ExcellentMigrations.AgeFilter do
  @moduledoc false
  # Chooses which migrations are checked, by timestamps in their names. All of them are by default.

  # Migrations older than that were probably already run, so it's worth to tell how to skip them
  @old_days 30

  @no_start_after [nil, false, ""]

  # If both options are set, a migration is checked if any of them allows it, because a missed danger is
  # worse than an unnecessary warning.
  def checked?(path, config, today \\ Date.utc_today()) do
    days = days(config)

    if start_after?(config) do
      created_after?(path, config[:start_after]) or
        (days != nil and read_date(path) != nil and not old?(path, days, today))
    else
      days == nil or not old?(path, days, today)
    end
  end

  # Returns the limit of age or nil if there is none
  defp days(config) do
    case config[:skip_older_than_days] do
      days when days in [nil, false] -> nil
      days when is_integer(days) and days > 0 -> days
      invalid -> raise ArgumentError, error_message(invalid)
    end
  end

  # Returns how many of skipped migrations are older than the limit, and the limit. Other files are
  # skipped only because of `start_after`.
  def count_old(skipped_paths, config) do
    days = days(config)
    {if(days, do: Enum.count(skipped_paths, &read_date/1), else: 0), days}
  end

  # Returns how many dangerous migrations are so old that skipping them can be suggested, and the
  # number of days that makes them old. Nothing is suggested if any of the options is already used.
  def count_to_skip(dangers, config, today \\ Date.utc_today()) do
    paths =
      if start_after?(config) or days(config) != nil,
        do: [],
        else: dangers |> Enum.map(& &1.path) |> Enum.uniq()

    {Enum.count(paths, &old?(&1, @old_days, today)), @old_days}
  end

  # Names without a date are never old
  defp old?(path, days, today) do
    date = read_date(path)
    date != nil and Date.diff(today, date) > days
  end

  defp start_after?(config), do: config[:start_after] not in @no_start_after

  # Ecto accepts any number in a name, e.g. `1_create_recipes.exs`, so it's not always a date. Time is
  # ignored, because it may be made up, e.g. 99:99:99.
  defp read_date(path) do
    with [_, year, month, day] when year >= "2000" <-
           Regex.run(~r/^(\d{4})(\d{2})(\d{2})\d*_/, Path.basename(path)),
         {:ok, date} <- Date.from_iso8601("#{year}-#{month}-#{day}") do
      date
    else
      _ -> nil
    end
  end

  defp created_after?(path, start_after) when is_integer(start_after),
    do: created_after?(path, Integer.to_string(start_after))

  # Strings are compared, so `start_after` can also be shorter than a timestamp, e.g. "20191026".
  # Files without a timestamp are not migrations and Ecto doesn't run them.
  defp created_after?(path, start_after) do
    # Any text that doesn't start with a digit is greater than all timestamps, so it would skip all files
    if not is_binary(start_after) or not Regex.match?(~r/^\d/, start_after) do
      raise ArgumentError,
            "invalid :start_after in :excellent_migrations config: #{inspect(start_after)}, " <>
              "expected a timestamp, e.g. \"20191026080101\""
    end

    case Regex.run(~r/^\d+(?=_)/, Path.basename(path)) do
      [timestamp] -> timestamp > start_after
      nil -> false
    end
  end

  defp error_message(invalid) do
    "invalid :skip_older_than_days in :excellent_migrations config: #{inspect(invalid)}, " <>
      "expected a number of days, e.g. 90"
  end
end
