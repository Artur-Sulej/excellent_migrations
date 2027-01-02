defmodule ExcellentMigrations.AgeFilterTest do
  use ExUnit.Case, async: true
  alias ExcellentMigrations.AgeFilter

  @today ~D[2027-01-02]

  # The same as in README. The date is the oldest one that is checked, or nil if all of them are.
  @scenarios [
    {[], nil},
    {[skip_older_than_days: 30], "20261203"},
    {[skip_older_than_days: 90], "20261004"},
    {[start_after: "20260601"], "20260601"},
    {[start_after: "20260601", skip_older_than_days: 90], "20260601"},
    {[start_after: "20261220", skip_older_than_days: 90], "20261004"},
    {[start_after: "20261220", skip_older_than_days: false], "20261220"},
    {[start_after: nil, skip_older_than_days: nil], nil},
    {[start_after: "", skip_older_than_days: 30], "20261203"}
  ]

  test "checks migrations that are new enough for any of the options" do
    for {config, oldest} <- @scenarios do
      assert checked?("20270102120000_a.exs", config), inspect(config)
      assert checked?("#{oldest || "20100101"}000001_a.exs", config), inspect(config)

      if oldest,
        do: refute(checked?("#{day_before(oldest)}235959_a.exs", config), inspect(config))
    end
  end

  test "counts days from today" do
    today = Date.utc_today()
    name = &(Calendar.strftime(Date.add(today, &1), "%Y%m%d") <> "000000_a.exs")

    assert AgeFilter.checked?(name.(-88), skip_older_than_days: 90)
    refute AgeFilter.checked?(name.(-92), skip_older_than_days: 90)
  end

  test "checks migrations with a date in the future" do
    assert checked?("20280101000000_a.exs", skip_older_than_days: 1)
  end

  test "reads a date also from names that are not made by Ecto" do
    for name <- [
          "20190101_a.exs",
          "2019010101_a.exs",
          "201901011200_a.exs",
          "20190101999999_a.exs",
          "20190101120000123_a.exs",
          "20190101000000_.exs"
        ] do
      refute checked?(name, skip_older_than_days: 90), name
    end
  end

  # Ecto accepts any number. Some names here are not migrations, but they were always checked too.
  @without_date [
    "1_create_recipes.exs",
    "001_create_recipes.exs",
    "0_a.exs",
    "20190_a.exs",
    "2019_01_01_a.exs",
    "20191301000000_a.exs",
    "20190230000000_a.exs",
    "00000101000000_a.exs",
    "19700101000000_a.exs",
    "1546300800_a.exs",
    "1546300800000_a.exs",
    "helpers.exs",
    "20190101000000.exs",
    "20190101000000-a.exs",
    "a_20190101000000_b.exs",
    ".formatter.exs"
  ]

  test "checks names without a date, no matter what the limit is" do
    for name <- @without_date,
        config <- [[], [skip_older_than_days: 1]],
        do: assert(checked?(name, config), name)
  end

  test "compares names without a date only with start_after" do
    for name <- @without_date, start_after <- ["1", "2019", "20260601"] do
      config = [start_after: start_after]

      assert checked?(name, config) == checked?(name, [skip_older_than_days: 30] ++ config),
             "#{name} #{start_after}"
    end

    assert checked?("2_a.exs", start_after: "1")
    refute checked?("1_a.exs", start_after: "1")
    refute checked?("helpers.exs", start_after: "1")
  end

  test "counts skipped migrations that are older than the limit" do
    paths = ["a/20190101000000_a.exs", "a/2019_a.exs", "a/helpers.exs"]
    assert {1, 30} == AgeFilter.count_old(paths, start_after: "2026", skip_older_than_days: 30)
    assert {1, 90} == AgeFilter.count_old(paths, skip_older_than_days: 90)
    assert {0, 90} == AgeFilter.count_old([], skip_older_than_days: 90)
    assert {0, nil} == AgeFilter.count_old(paths, start_after: "2026")
  end

  test "suggests to skip dangerous migrations older than 30 days if no option is used" do
    dangers =
      for name <- ["20261203_a.exs", "20261202_a.exs", "2019_a.exs", "helpers.exs"],
          line <- 1..2,
          do: %{type: :column_removed, path: "priv/repo/migrations/#{name}", line: line}

    for config <- [[], [start_after: nil, skip_older_than_days: false]],
        do: assert({1, 30} == AgeFilter.count_to_skip(dangers, config, @today))

    for config <- [[start_after: "2018"], [skip_older_than_days: 365]],
        do: assert({0, 30} == AgeFilter.count_to_skip(dangers, config, @today))
  end

  test "raises if the number of days is invalid" do
    for days <- [0, -1, 1.5, "90", true, :never, [months: 1]] do
      assert_raise ArgumentError,
                   ~r/invalid :skip_older_than_days .* expected a number of days/,
                   fn ->
                     checked?("20270102120000_a.exs", skip_older_than_days: days)
                   end
    end
  end

  defp checked?(name, config),
    do: AgeFilter.checked?("priv/repo/migrations/#{name}", config, @today)

  defp day_before(<<year::binary-size(4), month::binary-size(2), day::binary-size(2)>>) do
    "#{year}-#{month}-#{day}" |> Date.from_iso8601!() |> Date.add(-1) |> Date.to_iso8601(:basic)
  end
end
