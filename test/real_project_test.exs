defmodule ExcellentMigrations.RealProjectTest do
  # Builds the package and uses it in a new project, the same way as people do. Other tools read the
  # output, so a mistake there is not visible in tests of single modules. It takes long, so it has to be
  # turned on:
  #
  #     mix test --only real_project
  #     CREDO=1.5.0 mix test --only real_project
  #     ECTO_SQL="~> 3.15" DATABASE_URL=ecto://postgres:postgres@localhost/real_project mix test --only real_project
  #
  # `CREDO` is a version, `main`, or `newest`, which can be also a release candidate. It's the same for
  # `ECTO_SQL`, but without it tests that need a database are skipped.
  use ExUnit.Case

  @moduletag :real_project
  @moduletag timeout: :infinity

  @folder "priv/repo/migrations"
  @ecto_sql if System.get_env("ECTO_SQL") not in [nil, ""], do: System.get_env("ECTO_SQL")

  # File, its dangers as line and title, and lines that are hidden only in Credo
  @migrations [
    {"20190101000000_create_recipes.exs", [], [],
     """
     create table(:recipes) do
       add :name, :text
     end
     """},
    {"20190102000000_drop_soups.exs", [{5, "Table dropped"}], [], "drop table(:soups)"},
    {"20900101000000_change_recipes.exs",
     [{6, "Required column added"}, {9, "Index not concurrently"}], [],
     """
     alter table(:recipes) do
       add :size, :integer, null: false
     end

     create index(:recipes, [:name])
     """},
    {"20900102000000_hidden.exs", [{9, "Table dropped"}], [9],
     """
     # excellent_migrations:safety-assured-for-next-line column_removed
     alter table(:recipes), do: remove(:size)

     # credo:disable-for-next-line
     drop table(:stews)
     """}
  ]

  setup_all do
    folder = Path.expand("tmp/real_project")
    File.rm_rf!(folder)
    project = Path.join(folder, "app")
    File.mkdir_p!(Path.join(project, @folder))
    File.mkdir_p!(Path.join(project, "config"))

    {log, code} =
      System.cmd("mix", ["hex.build", "--unpack", "-o", Path.join(folder, "package")],
        stderr_to_stdout: true
      )

    assert code == 0, log

    credo = credo_dependency(System.get_env("CREDO"))
    File.write!(Path.join(project, "mix.exs"), mix_exs(credo, @ecto_sql))
    File.write!(Path.join(project, ".credo.exs"), credo_config(System.get_env("CREDO")))
    File.write!(Path.join(project, "config/config.exs"), config(System.get_env("DATABASE_URL")))

    if @ecto_sql do
      File.mkdir_p!(Path.join(project, "lib"))

      File.write!(Path.join(project, "lib/repo.ex"), """
      defmodule App.Repo do
        use Ecto.Repo, otp_app: :app, adapter: Ecto.Adapters.Postgres
      end
      """)
    end

    for command <- [["deps.get"], ["compile"]] do
      result = run(project, command)
      assert result.code == 0, result.stdout <> result.stderr
    end

    # The first run may print that something was compiled
    run(project, ["credo"])

    [_, version] = Regex.run(~r/@version "(.+)"/, File.read!("#{project}/deps/credo/mix.exs"))
    IO.puts("Credo #{version}, Elixir #{System.version()}")
    %{project: project, credo: version}
  end

  setup %{project: project} do
    File.rm_rf!(Path.join(project, @folder))
    for {name, _, _, code} <- @migrations, do: create_migration(project, name, code)
    :ok
  end

  describe "mix excellent_migrations.check_safety" do
    test "reports all dangers, also if output is saved in GitHub Actions", %{project: project} do
      result = run(project, ["excellent_migrations.check_safety"])
      assert result.code == 1
      assert expected_dangers() == dangers_from_report(result.stdout)
      assert [] == github_warnings(project, result)

      in_github = run(project, ["excellent_migrations.check_safety"], github: true)
      assert {result.code, result.stdout} == {in_github.code, in_github.stdout}
      assert places(expected_dangers()) == github_warnings(project, in_github)
    end

    test "checks chosen files and tells that they are safe", %{project: project} do
      path = "#{@folder}/20190101000000_create_recipes.exs"
      result = run(project, ["excellent_migrations.check_safety", "--paths", path])

      assert {0, "No dangerous operations detected in migrations.\n", ""} ==
               {result.code, result.stdout, result.stderr}
    end
  end

  describe "mix credo" do
    test "shows the same dangers in all formats", %{project: project, credo: version} do
      formats = [[], ["--strict"], ["--format", "oneline"], ["--format", "flycheck"]]

      for args <- formats ++ [["--format", "json"] | sarif(version)] do
        result = run(project, ["credo" | args])
        assert result.code == 16, inspect({args, result})
        assert places(expected_issues()) == places_from_credo(args, result.stdout), inspect(args)
        assert [] == github_warnings(project, result), inspect(args)

        # Each warning is shown once, and the output is not changed, because it may be read by tools
        in_github = run(project, ["credo" | args], github: true)
        assert result.code == in_github.code
        assert {args, lines(result.stdout)} == {args, lines(in_github.stdout)}
        assert places(expected_issues()) == github_warnings(project, in_github), inspect(args)
      end
    end

    # Only Credo 1.8 has this format. Older versions silently use the default one.
    test "shows each warning once with its own format for GitHub", %{project: project} do
      result = run(project, ["credo", "--format", "github"], github: true)
      assert places(expected_issues()) == github_warnings(project, result)
    end

    test "has full messages in JSON", %{project: project} do
      %{stdout: json} = run(project, ["credo", "--format", "json"], github: true)
      %{"issues" => issues} = Jason.decode!(json)

      actual =
        for %{"filename" => path, "line_no" => line, "message" => message} <- issues do
          assert message =~ ~r/^[^.]+\. .+ Fix: .+ More: https:\S+$/
          {Path.basename(path), line, message |> String.split(".") |> hd()}
        end

      assert expected_issues() == Enum.sort(actual)
    end

    test "has nothing to report if migrations are safe", %{project: project} do
      for {name, [_ | _], _, _} <- @migrations, do: File.rm!(Path.join([project, @folder, name]))
      result = run(project, ["credo"], github: true)

      assert {0, [], []} ==
               {result.code, places_from_text(result.stdout), github_warnings(project, result)}
    end
  end

  # Issues from before are hidden there, so they can't be shown in GitHub or counted either
  test "mix credo diff shows only new issues", %{project: project, credo: version} do
    on_exit(fn -> File.rm_rf!(Path.join(project, ".git")) end)
    user = ["-c", "user.name=a", "-c", "user.email=a@example.com"]

    for args <- [
          ["init", "-q"],
          ["add", @folder, "mix.exs", ".credo.exs"],
          user ++ ["commit", "-q", "-m", "a"]
        ],
        do: assert({_, 0} = System.cmd("git", args, cd: project, stderr_to_stdout: true))

    create_migration(project, "20900103000000_new.exs", "drop table(:salads)")
    # Versions from 1.7.0 to 1.7.3 ignore the commit without this option, and 1.5 doesn't have it
    from = if Version.match?(version, ">= 1.6.0-rc.0"), do: ["--from-git-ref"], else: []
    result = run(project, ["credo", "diff"] ++ from ++ ["HEAD"], github: true)
    assert [{"20900103000000_new.exs", 5}] == places_from_text(result.stdout)
    assert [] == github_warnings(project, result) -- [{"20900103000000_new.exs", 5}]
    refute result.stderr =~ "Dangerous migrations"
  end

  # Credo is optional
  test "everything else works without Credo", %{project: project} do
    folder = project <> "_without_credo"
    File.rm_rf!(folder)
    File.mkdir_p!(Path.join(folder, "priv/repo"))
    File.cp_r!(Path.join(project, @folder), Path.join(folder, @folder))
    File.write!(Path.join(folder, "mix.exs"), mix_exs(nil, nil))

    for command <- ["deps.get", "compile"] do
      result = run(folder, [command])
      assert result.code == 0, inspect(result)
      refute result.stdout <> result.stderr =~ "warning:", inspect(result)
    end

    result = run(folder, ["excellent_migrations.check_safety"])
    assert {1, ""} == {result.code, result.stderr}
    assert expected_dangers() == dangers_from_report(result.stdout)

    [_, readme] = Regex.run(~r/You can also read it offline in (.+)/, result.stdout)
    assert File.regular?(Path.expand(readme, folder)), readme
  end

  describe "old migrations" do
    @suggestion "Dangerous migrations older than 30 days: 1."

    test "are checked, and how to skip them is told once to people", %{project: project} do
      result = run(project, ["excellent_migrations.check_safety"])
      assert {1, 0} == {count(result.stdout, @suggestion), count(result.stderr, @suggestion)}

      for args <- [[], ["--strict"], ["--format", "oneline"]] do
        result = run(project, ["credo" | args])
        assert {1, 0} == {count(result.stderr, @suggestion), count(result.stdout, @suggestion)}
      end

      path = "#{@folder}/20190102000000_drop_soups.exs"

      for args <- [["--format", "json"], ["--format", "flycheck"], ["--read-from-stdin", path]] do
        result = run(project, ["credo" | args], input: path)
        refute result.stdout <> result.stderr =~ "Dangerous migrations", inspect(args)
      end
    end

    test "are skipped if it's configured", %{project: project} do
      path = Path.join(project, "config/config.exs")
      config = File.read!(path)

      # The next run prints that it was compiled again, so it can't be in another test
      on_exit(fn ->
        File.write!(path, config)
        run(project, ["credo"])
      end)

      File.write!(path, config <> "\nconfig :excellent_migrations, skip_older_than_days: 90\n")
      run(project, ["credo"])

      result = run(project, ["excellent_migrations.check_safety"])
      expected = Enum.reject(expected_dangers(), fn {name, _, _} -> name =~ "drop_soups" end)
      assert expected == dangers_from_report(result.stdout)
      assert result.stdout =~ "Skipped 2 migrations older than 90 days."

      result = run(project, ["credo"])
      expected = Enum.reject(expected_issues(), fn {name, _, _} -> name =~ "drop_soups" end)
      assert places(expected) == places_from_text(result.stdout)
      refute result.stderr =~ "Dangerous migrations"
    end
  end

  defp count(text, part), do: length(String.split(text, part)) - 1

  if @ecto_sql do
    defp tables(project) do
      code =
        ~s|{:ok, tables, _} = Ecto.Migrator.with_repo(App.Repo, & &1.query!("SELECT tablename FROM pg_tables").rows)|

      %{stdout: stdout} =
        run(project, ["run", "--no-start", "-e", "#{code}; IO.inspect(tables, limit: :infinity)"])

      stdout
    end

    describe "with Ecto and a database" do
      setup %{project: project} do
        File.rm_rf!(Path.join(project, @folder))
        for task <- ["ecto.drop", "ecto.create"], do: assert(run(project, [task]).code == 0)
        :ok
      end

      test "runs migrations only if all of them are safe", %{project: project} do
        create_migration(project, "20900101000000_create.exs", "create table(:recipes)")
        result = run(project, ["excellent_migrations.migrate"])
        assert result.code == 0, inspect(result)
        assert tables(project) =~ "recipes"

        create_migration(project, "20900102000000_create.exs", "create table(:soups)")
        create_migration(project, "20900103000000_drop.exs", "drop table(:recipes)")
        result = run(project, ["excellent_migrations.migrate"])
        assert result.code == 1, inspect(result)
        assert result.stdout =~ "[error] Table dropped"
        assert tables(project) =~ "recipes"
        refute tables(project) =~ "soups"
      end

      # Ecto and the check have to understand names in the same way, or something would be run unchecked
      test "all names accepted by Ecto are checked", %{project: project} do
        names =
          ~w(1_a 002_b 2019_01_01_c 20190101_d 201901011200_e 1546300800_f 20191301000000_g 20991231000000_h)

        for name <- names,
            do: create_migration(project, "#{name}.exs", "create table(:table_#{name})")

        assert run(project, ["excellent_migrations.migrate"]).code == 0
        created = tables(project)
        for name <- names, do: assert(created =~ "table_#{name}", name)

        for name <- names,
            do: create_migration(project, "#{name}.exs", "drop table(:table_#{name})")

        report = run(project, ["excellent_migrations.check_safety"]).stdout
        for name <- names, do: assert(report =~ "/#{name}.exs:5", name)
      end

      # If it fails, there is something new in Ecto. Check if it can be dangerous and if it's detected,
      # and add it here.
      test "all functions and callbacks for migrations are known", %{project: project} do
        code = """
        functions = Ecto.Migration.__info__(:functions) ++ Ecto.Migration.__info__(:macros)
        callbacks = Ecto.Migration.behaviour_info(:callbacks)
        IO.puts("names: " <> Enum.join(Keyword.keys(functions) ++ Keyword.keys(callbacks), " "))
        """

        %{stdout: stdout} = run(project, ["run", "--no-start", "-e", code])
        [_, names] = Regex.run(~r/names: (.+)/, stdout)

        known = ~w(
          __before_compile__ __prefix__ __primary_key__ __using__ add add_if_not_exists after_begin
          after_transaction alter before_commit before_transaction constraint create
          create_if_not_exists direction drop drop_if_exists execute execute_file flush fragment
          index modify prefix references remove remove_if_exists rename repo table timestamps
          unique_index
        )

        assert [] == Enum.uniq(String.split(names)) -- known
      end
    end
  end

  defp expected_dangers do
    Enum.sort(
      for {name, dangers, _, _} <- @migrations, {line, title} <- dangers, do: {name, line, title}
    )
  end

  defp expected_issues do
    hidden = for {name, _, lines, _} <- @migrations, line <- lines, do: {name, line}
    Enum.reject(expected_dangers(), fn {name, line, _} -> {name, line} in hidden end)
  end

  defp places(dangers), do: for({name, line, _title} <- dangers, do: {name, line})

  defp dangers_from_report(report) do
    sections = Regex.split(~r/^\[warning\] /m, report, trim: true)

    Enum.sort(
      for section <- sections,
          [title | _] = String.split(section, "\n"),
          {name, line} <- places_from_text(section),
          do: {name, line, title}
    )
  end

  defp places_from_credo(["--format", "json"], json) do
    for(
      %{"filename" => path, "line_no" => line} <- Jason.decode!(json)["issues"],
      do: {Path.basename(path), line}
    )
    |> Enum.sort()
  end

  defp places_from_credo(["--format", "sarif"], json) do
    for(
      run <- Jason.decode!(json)["runs"],
      result <- run["results"],
      %{"physicalLocation" => location} <- result["locations"],
      do: {Path.basename(location["artifactLocation"]["uri"]), location["region"]["startLine"]}
    )
    |> Enum.sort()
  end

  defp places_from_credo(_args, text), do: places_from_text(text)

  defp places_from_text(text) do
    ~r/#{@folder}\/(\d+_\w+\.exs):(\d+)/
    |> Regex.scan(text)
    |> Enum.map(fn [_, name, line] -> {name, String.to_integer(line)} end)
    |> Enum.sort()
  end

  # Older versions silently use the default format instead
  defp sarif(credo_version),
    do: if(Version.match?(credo_version, ">= 1.7.0-rc.0"), do: [["--format", "sarif"]], else: [])

  defp github_warnings(project, %{stdout: stdout, stderr: stderr}) do
    for [_, path, line] <- Regex.scan(~r/^::\w+ file=(.+?),line=(\d+)/m, stdout <> "\n" <> stderr) do
      # GitHub needs it in paths from Windows, e.g. `D:/a`
      path = String.replace(path, "%3A", ":")
      assert Path.dirname(Path.expand(path, project)) == Path.join(project, @folder)
      {Path.basename(path), String.to_integer(line)}
    end
    |> Enum.sort()
  end

  # Their order is random in older versions of Credo, and the time is different each time
  defp lines(output) do
    ~r/[\d.]+ ?(milli)?s(econds?)?\b/
    |> Regex.replace(output, "")
    |> String.split("\n")
    |> Enum.sort()
  end

  defp create_migration(project, name, code) do
    path = Path.join([project, @folder, name])
    File.mkdir_p!(Path.dirname(path))
    [timestamp | _] = String.split(name, "_")

    File.write!(path, """
    defmodule Migration#{timestamp} do
      use Ecto.Migration

      def change do
    #{String.replace(String.trim(code), ~r/^(?=.)/m, "    ")}
      end
    end
    """)
  end

  # Output for people and for tools has to be separate, so `System.cmd/3` is not enough
  defp run(project, args, opts \\ []) do
    env = [
      {"MIX_ENV", "dev"},
      {"NO_COLOR", "1"},
      {"GITHUB_ACTIONS", if(opts[:github], do: "true")}
    ]

    stderr = Path.join(project, "stderr.txt")
    input = opts[:input] || "/dev/null"
    args = ["-c", ~s(exec mix "$@" 2> stderr.txt < "#{input}"), "sh" | args]
    {stdout, code} = System.cmd("sh", args, cd: project, env: env)
    %{stdout: stdout, stderr: File.read!(stderr), code: code}
  end

  defp credo_config(version) do
    check = "{ExcellentMigrations.CredoCheck.MigrationsSafety, []}"

    # Credo 1.5 silently ignores the other form
    checks = if version && version =~ ~r/^1\.5/, do: "[#{check}]", else: "%{enabled: [#{check}]}"
    ~s|%{configs: [%{name: "default", files: %{included: ["#{@folder}"]}, checks: #{checks}}]}|
  end

  defp credo_dependency(nil), do: credo_dependency("~> 1.5")

  defp credo_dependency("main"),
    do: ~s|{:credo, github: "rrrene/credo", override: true, only: :dev, runtime: false}|

  defp credo_dependency(version),
    do: ~s|{:credo, "#{version("credo", version)}", override: true, only: :dev, runtime: false}|

  defp version(package, "newest") do
    {json, 0} = System.cmd("curl", ["-sSf", "https://hex.pm/api/packages/#{package}"])
    json |> Jason.decode!() |> Map.fetch!("latest_version")
  end

  defp version(_package, version), do: version

  defp mix_exs(credo, ecto_sql) do
    library = ~s|{:excellent_migrations, path: "../package", only: :dev, runtime: false}|

    ecto =
      if ecto_sql,
        do: ~s|{:ecto_sql, "#{version("ecto_sql", ecto_sql)}"}, {:postgrex, ">= 0.0.0"}|

    """
    defmodule App.MixProject do
      use Mix.Project

      def project do
        [
          app: :app,
          version: "0.1.0",
          deps: [
            #{[credo, library, ecto] |> Enum.filter(& &1) |> Enum.join(",\n        ")}
          ]
        ]
      end
    end
    """
  end

  defp config(nil), do: "import Config\n"

  defp config(database_url) do
    """
    import Config
    config :logger, level: :warning
    config :app, ecto_repos: [App.Repo]
    config :app, App.Repo, url: "#{database_url}"
    """
  end
end
