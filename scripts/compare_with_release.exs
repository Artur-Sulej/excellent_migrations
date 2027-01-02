# Compares results of this version with the last one released on Hex, on migrations from public projects.
# It only reads them, and never runs them.
#
#     elixir scripts/compare_with_release.exs
#     elixir scripts/compare_with_release.exs 0.3.0
#
# It prints Markdown, which CI shows in the summary of a run. A difference is not an error, but each one
# has to be wanted, and described in the changelog.

defmodule CompareWithRelease do
  # Commits are fixed, so that only changes in this library change the results
  @projects [
    {"Logflare/logflare", "5ed80f3b85f128d2a7c9c7826d2814cfcf99d5bb"},
    {"firezone/firezone", "1971bae25064134adc07f00441e24d39d37bdfa2"},
    {"hexpm/hexpm", "d572c703d9a63544434081408a9fecf1d319bcd2"},
    {"mbta/skate", "f91139188de61074e98f817b64e2505f68c61ae0"},
    {"papercups-io/papercups", "6a6f5adc7f0cef5813b2c2f1c0659922defaf976"},
    {"plausible/analytics", "943acc2bc50240f556fffb1ae43a9810898b456e"},
    {"supabase/realtime", "1a2e6a2ff92bf9ecc199ef6fe8409878cd95730f"},
    {"teslamate-org/teslamate", "e3cac9061541f13f03768f202992637c011a89b7"},
    # It has also a repo with another name
    {"tuist/tuist", "37dbb6dbf90fab9a50e63795a808238d0814a0bf"}
  ]

  # It's run in each version. Other functions are not public, so they may be different.
  @check ~S"""
  [list, output] = System.argv()
  paths = list |> File.read!() |> String.split("\n", trim: true)

  check = fn ->
    result = ExcellentMigrations.Runner.check_migrations(migrations_paths: paths)
    dangers = with {:dangerous, dangers} <- result, do: dangers, else: (:safe -> [])
    Enum.map(dangers, &"#{&1.path}:#{&1.line} #{&1.type}")
  end

  {time, rows} = :timer.tc(check)

  # Half of dangers is visible only with these options
  Application.put_env(:excellent_migrations, :check_down, true)
  optional = [:index_dropped, :migration_not_reversible, :string_column_added]
  Application.put_env(:excellent_migrations, :enable_checks, optional)
  more_rows = Enum.map(check.() -- rows, &(&1 <> "_with_options"))

  File.write!(output, Enum.join(["#{div(time, 1000)}" | rows ++ more_rows], "\n"))
  """

  @max_examples 20

  def run do
    folder = Path.expand("tmp/compare_with_release")
    File.rm_rf!(folder)
    File.mkdir_p!(folder)

    @projects
    |> Task.async_stream(&download(&1, folder), timeout: :infinity)
    |> Stream.run()

    paths =
      for path <- Path.wildcard(folder <> "/projects/**/migrations/**/*.exs"),
          Path.basename(path) =~ ~r/^\d+_/,
          do: path

    if length(paths) < 1000, do: raise("only #{length(paths)} migrations were downloaded")

    list = Path.join(folder, "paths.txt")
    File.write!(list, Enum.join(paths, "\n"))

    release = Path.join(folder, "release")

    fetch = ["hex.package", "fetch", "excellent_migrations" | System.argv()]
    command("mix", fetch ++ ["--unpack", "-o", release], ".")

    [_, version] = Regex.run(~r/@version "(.+)"/, File.read!(release <> "/mix.exs"))

    {old_time, old} = check(release, list, Path.join(folder, "old.txt"))
    {new_time, new} = check(File.cwd!(), list, Path.join(folder, "new.txt"))

    IO.puts("""
    ## Comparison with #{version}

    #{length(paths)} migrations from #{length(@projects)} public projects. It took #{old_time} ms in #{version} and #{new_time} ms now.

    #{describe(old -- new, new -- old, folder)}
    """)
  end

  defp download({name, commit}, folder) do
    project = Path.join([folder, "projects", String.replace(name, "/", "_")])
    File.mkdir_p!(project)

    for args <- [
          ~w(init -q),
          ["remote", "add", "origin", "https://github.com/#{name}.git"],
          ["sparse-checkout", "set", "--no-cone", "**/migrations/**/*.exs"],
          ~w(fetch -q --depth 1 --filter=blob:none origin #{commit}),
          ~w(checkout -q FETCH_HEAD)
        ],
        do: command("git", args, project)
  end

  # Credo is optional, so it's not needed here
  defp check(version, list, output) do
    script = Path.join(Path.dirname(list), "check.exs")
    File.write!(script, @check)
    command("mix", ["run", "--no-deps-check", "--no-start", script, list, output], version)
    [time | dangers] = output |> File.read!() |> String.split("\n", trim: true)
    {String.to_integer(time), dangers}
  end

  defp command(name, args, folder) do
    env = [{"MIX_ENV", "prod"}, {"GIT_TERMINAL_PROMPT", "0"}]
    {log, code} = System.cmd(name, args, cd: folder, env: env, stderr_to_stdout: true)
    if code != 0, do: raise("#{name} #{Enum.join(args, " ")} failed in #{folder}:\n#{log}")
  end

  defp describe([], [], _folder), do: "No differences."

  defp describe(gone, added, folder),
    do: [section("No longer reported", gone, folder), section("New", added, folder)]

  defp section(title, dangers, folder) do
    types = Enum.group_by(dangers, &(&1 |> String.split(" ") |> List.last()))

    for {type, dangers} <- types do
      examples = dangers |> Enum.take(@max_examples) |> Enum.map(&"- #{link(&1, folder)}\n")
      "### #{title}: #{type}, #{length(dangers)}\n\n#{examples}\n"
    end
  end

  defp link(danger, folder) do
    [_, project, path, line] =
      Regex.run(~r/^#{Regex.escape(folder)}\/projects\/([^\/]+)\/(.+):(\d+) /, danger)

    {name, commit} =
      Enum.find(@projects, fn {name, _} -> String.replace(name, "/", "_") == project end)

    "[#{name}: #{Path.basename(path)}:#{line}](https://github.com/#{name}/blob/#{commit}/#{path}#L#{line})"
  end
end

CompareWithRelease.run()
