# Checks that everything is ready to publish a new version. `mix hex.publish` runs it first, and stops if
# anything is wrong. It can be also run alone:
#
#     mix run --no-start scripts/release_check.exs

defmodule ReleaseCheck do
  @repository "https://api.github.com/repos/Artur-Sulej/excellent_migrations"
  @package "https://hex.pm/api/packages/excellent_migrations"

  # CI has to pass before the version is published, and it can take more than one day
  @max_days_since_date 3

  # Names of jobs start with them. Each of them has to pass for exactly the same commit.
  @required_jobs [
    "Build and test",
    "Real project",
    "Comparison with the last release",
    "Newest versions"
  ]

  def run do
    version = Mix.Project.config()[:version]
    commit = git(["rev-parse", "HEAD"])
    problems = files(version) ++ release(version) ++ commit(commit)

    if problems != [] do
      Mix.raise(
        "Version #{version} can't be published yet:\n" <> Enum.map_join(problems, &"- #{&1}\n")
      )
    end

    Mix.shell().info("""
    Version #{version} passed all automatic checks in commit #{String.slice(commit, 0, 7)}.

    They don't tell about these, so make sure that they are done:
    - Somebody else than the author reviewed this commit
    - Each difference in the summary of "Comparison with the last release" is wanted
    - Claims about what blocks a table were checked on real databases
    """)
  end

  defp files(version) do
    changelog = File.read!("CHANGELOG.md")
    readme = File.read!("README.md")
    {{year, month, day}, _time} = :calendar.local_time()
    today = Date.new!(year, month, day)

    [title | _] =
      titles =
      for days <- 0..@max_days_since_date, do: "## [#{version}] - #{Date.add(today, -days)}\n"

    [_, unreleased] = Regex.run(~r/^## \[Unreleased\]\n(.*?)^## \[/ms, changelog)
    requirement = "~> " <> (version |> String.split(".") |> Enum.take(2) |> Enum.join("."))

    other_links =
      for [_, linked] <- Regex.scan(~r/blob\/v([^\/]+)\//, readme),
          linked != version,
          uniq: true,
          do: linked

    [
      {String.contains?(changelog, titles),
       "CHANGELOG.md doesn't have \"#{String.trim(title)}\""},
      {String.contains?(changelog, "/compare/v#{version}...HEAD\n[#{version}]: "),
       "CHANGELOG.md doesn't have links to this version at the end"},
      {String.trim(unreleased) == "", "CHANGELOG.md has changes in Unreleased"},
      {String.contains?(readme, "{:excellent_migrations, \"#{requirement}\""),
       "README.md doesn't tell to install \"#{requirement}\""},
      {other_links == [], "README.md has links to versions #{Enum.join(other_links, ", ")}"}
    ]
    |> problems()
  end

  defp commit(commit) do
    master = fetch!("#{@repository}/commits/master")["sha"]

    # Ignored files from `lib` would be added to the package too
    clean? =
      git(["status", "--porcelain"]) <> git(["status", "--porcelain", "--ignored", "lib"]) == ""

    # Results of CI can be read only for commits that are on GitHub
    problems([{clean?, "There are changes that are not committed"}]) ++
      if(master == commit, do: jobs(commit), else: ["The commit is not the last one in master"])
  end

  defp release(version) do
    versions = Enum.map(fetch!(@package)["releases"], & &1["version"])
    problems([{version not in versions, "It's already published"}])
  end

  defp jobs(commit) do
    %{"check_runs" => runs} = fetch!("#{@repository}/commits/#{commit}/check-runs?per_page=100")

    # If a workflow was started again, results of the previous one are here too
    jobs =
      for {_name, runs} <- Enum.group_by(runs, & &1["name"]), do: Enum.max_by(runs, & &1["id"])

    for name <- @required_jobs,
        jobs = Enum.filter(jobs, &String.starts_with?(&1["name"], name)),
        problem <- job_problems(name, jobs),
        do: problem
  end

  defp job_problems("Newest versions", []),
    do: ["\"Newest versions\" was not run for this commit: gh workflow run newest_versions.yml"]

  defp job_problems(name, []), do: ["\"#{name}\" was not run for this commit"]

  defp job_problems(_name, jobs) do
    for %{"name" => name, "conclusion" => conclusion} <- jobs,
        conclusion != "success",
        do: "\"#{name}\" has not passed: #{conclusion || "it's still running"}"
  end

  defp problems(checks), do: for({passed?, problem} <- checks, not passed?, do: problem)

  defp git(args) do
    {output, 0} = System.cmd("git", args)
    String.trim(output)
  end

  defp fetch!(url) do
    case System.cmd("curl", ["-sSfL", "--retry", "3", url], stderr_to_stdout: true) do
      {json, 0} -> Jason.decode!(json)
      {error, _code} -> Mix.raise("Can't check #{url}: #{error}")
    end
  end
end

ReleaseCheck.run()
