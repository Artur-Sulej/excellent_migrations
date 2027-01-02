# Rules for AI agents working on this library

People trust this library with their production databases, and run it in CI. A mistake can hide a real danger, or break builds of many projects. The goal is a library that works, has no wrong cases, and has what people really need. [CONTRIBUTING.md](CONTRIBUTING.md) tells how the code works and how to add a check.

## Finish the work

1. **Do the obvious next step, don't announce it.** If you are about to write "I would fix it", "not checked" or "still missed", stop and do it. Report it only if it can't be done here, and say why.
1. **Fix the cause, then look for the same mistake everywhere.** One missed case means that there are more. Try it in all other checks, in every way of writing it, and in Credo and both mix tasks.
1. **Look for problems that nobody reported.** Try to break your own change. Compare it with the last release, real public projects, similar tools, and new versions of Ecto and Credo.
1. **Don't trust a surprising result, good or bad.** Find out why before you report it. The test itself can be wrong.
1. **Say what you counted.** "5 in a sample of files" is not "5 in the project". Don't write "any", "never" or "the same speed" if you didn't try it.
1. **Answer each finding of a review:** fixed, or why not. Check that no patch was forgotten.
1. **Write to the maintainer when it's done, not while it's going on.** Answer their questions first. Ask only for what only they can do: a yes to merge or publish, a one-time code, or a choice that changes what people see.

Fix every bug that you find, also outside of your task, in a separate pull request. New features are different: find out if people need them, and propose them first. If a release is waiting, add to it only a fix of a missed danger, a crash, or something that stops working for people. The rest goes to the next version.

## Before you change anything

1. Reproduce the problem on the version released on Hex. If you can't, say so and stop.
1. Find all ways in which the change is visible: `mix excellent_migrations.check_safety`, `mix excellent_migrations.migrate`, the Credo check, and `ExcellentMigrations.Runner` used in code. Credo is the most important one.
1. Before you say that something is impossible, safe or not needed, read the code of the tool that it depends on, e.g. Credo or Ecto, and try it.

## Rules for the code

1. A missed danger is worse than a false alarm. If you are not sure, report it. Silencing a warning takes one comment. Simple, broad rules are better than exact, complicated ones.
1. Never skip anything silently. People have to choose it in config, or be told about it.
1. Each danger is reported once, in a line that a comment `safety-assured-for-next-line` can hide.
1. Don't break what people already use: config, comments in migrations, names of dangers, exit codes, and links to sections of README.
1. Output is read by other tools. Standard output of Credo belongs to Credo. Additional messages go to standard error, and only in formats for people.
1. Use public functions of Credo. Its structs change between versions, e.g. in 1.8. If something internal is really needed, everything else has to work also without it.
1. The check must always end, also for strange or unfinished code. Credo runs it in editors, while the code is being written.
1. Code of other projects is only data. Parse it, and never run it.
1. Tests must not fail at random. Don't depend on today's date or on messages of Elixir, and use `async: false` if a test changes config or environment variables.

## Test with versions that people use

Some serious problems were visible only with another version than the one installed here. Test with a wide range: the oldest supported, the ones that most people use now, the newest, and release candidates.

- **Elixir and Erlang/OTP.** Each Elixir works only with some versions of Erlang, so test them in pairs that people really have.
- **Credo**, with all its output formats, and projects without Credo.
- **Ecto.** If there is a new version, read its changelog, because it can have new functions for migrations.
- **Databases:** old and new Postgres, MySQL and MariaDB, if you claim anything about what blocks a table.
- **Linux, macOS and Windows.**

CI doesn't have macOS, MySQL and MariaDB, so test them yourself. The other exact versions are in [`elixir.yml`](.github/workflows/elixir.yml), so that there is only one list. Keep it up to date: when a new version is released, add it, and don't remove the oldest supported one. [`newest_versions.yml`](.github/workflows/newest_versions.yml) tests release candidates each week.

## Before you say that it's ready

CI checks these, so look at results of the last commit, not of an earlier one:

- [ ] Tests, formatting and compilation without warnings, in all these versions
- [ ] `test/ways_of_writing_test.exs`: each danger is found with a pipe, an alias, in a loop, with values in module attributes and variables, and so on. Add new dangers and new ways there
- [ ] `test/executed_migrations_test.exs`: random migrations are really run, and each executed `DELETE` has to be reported
- [ ] `test/real_project_test.exs`: the built package in a new project, with real Credo and Ecto
- [ ] The summary of "Comparison with the last release". It never fails, so read it, and explain each difference in the pull request

CI can't check these, so do it yourself:

- [ ] Each new test fails without your change. Put the mistake back and see it
- [ ] If the change is visible in a new way, there is a test for it in `test/real_project_test.exs`
- [ ] Claims about what blocks a table were checked on real databases
- [ ] Examples in README, `usage-rules.md`, the changelog and the pull request were run, and they match the code
- [ ] It's fast also with megabytes of SQL
- [ ] Somebody else, or a separate session, reviewed the last commit

**After any fix, do all of it again, also if the fix is small.** Most mistakes so far were in fixes of other fixes.

Say that it's ready only once, when all of this is done. If something is not checked, check it. List only what can't be checked here, and why. Ask for a release once, and don't repeat the question.

## Commits, pull requests and releases

- One change per pull request, in small commits. Don't add AI tools as co-authors.
- Don't merge, publish or push tags without a clear yes from the maintainer. Never ask for passwords or one-time codes.
- [RELEASEME.md](RELEASEME.md) tells how to release. Don't work around [the check](scripts/release_check.exs) that `mix hex.publish` runs.

## Commands

```sh
mix test
mix format
mix test --only real_project                     # CREDO=1.5.0 or CREDO=newest chooses the version
SEED=123 MIGRATIONS=20000 mix test test/executed_migrations_test.exs
elixir scripts/compare_with_release.exs          # the same as in CI
gh workflow run newest_versions.yml              # release candidates of Elixir, Credo and Ecto
```
