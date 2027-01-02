# Rules for AI agents working on this library

People trust this library with their production databases, and run it in CI. A mistake can hide a real danger, or break builds of many projects. [CONTRIBUTING.md](CONTRIBUTING.md) tells how the code works and how to add a check. These rules are about not breaking anything.

## Before you change anything

1. Reproduce the problem on the version released on Hex. If you can't, say so and stop.
1. Find all ways in which the change is visible: `mix excellent_migrations.check_safety`, `mix excellent_migrations.migrate`, the Credo check, and `ExcellentMigrations.Runner` used in code. Credo is the most important one.
1. Before you say that something is impossible, safe or not needed, read the code of the tool that it depends on, e.g. Credo or Ecto, and try it.
1. Don't add anything that nobody asked for. Propose it instead.

## Rules for the code

1. A missed danger is worse than a false alarm. If you are not sure, report it. Silencing a warning takes one comment.
1. Find a danger in every way it can be written: with a pipe, an alias, `&drop/1`, in a loop, and with a table, type, options or SQL in a module attribute or a variable. See `test/ast_normalizer_test.exs`.
1. Never skip anything silently. People have to choose it in config, or be told about it.
1. Don't break what people already use: config, comments in migrations, names of dangers, exit codes, and links to sections of README.
1. Output is read by other tools. Standard output of Credo belongs to Credo. Additional messages go to standard error, and only in formats for people.
1. Use public functions of Credo. Its structs change between versions, e.g. in 1.8. If something internal is really needed, everything else has to work also without it.
1. Support Elixir 1.11, Credo 1.5.0, projects without Credo, and Windows. Don't use newer functions.

## Before you say that it's ready

CI checks these, so look at results of the last commit, not of an earlier one:

- [ ] Tests, formatting and compilation without warnings, on Elixir from 1.11 to the newest and in Windows
- [ ] `test/real_project_test.exs`: the built package in a new project, with all formats of Credo, with old and new versions of Credo and Ecto
- [ ] The summary of "Comparison with the last release". It never fails, so read it, and explain each difference in the pull request

CI can't check these, so do it yourself:

- [ ] Each new test fails without your change
- [ ] If the change is visible in a new way, there is a test for it in `test/real_project_test.exs`
- [ ] Claims about what blocks a table were checked on real databases, old and new versions of Postgres, MySQL and MariaDB
- [ ] Examples in README, `usage-rules.md`, the changelog and the pull request were run, and they match the code
- [ ] It's fast also with a migration that has megabytes of SQL
- [ ] Somebody else, or a separate session, reviewed the last commit

**After any fix, do all of it again, also if the fix is small.** Most mistakes so far were in fixes of other fixes.

Say that it's ready only once, when all of this is done. List what was not checked. Don't ask for a release before.

## Commits, pull requests and releases

- One change per pull request, in small commits. Don't add AI tools as co-authors.
- Don't merge, publish or push tags without a clear yes from the maintainer. Never ask for passwords or one-time codes.
- [RELEASEME.md](RELEASEME.md) tells how to release. Don't work around [the check](scripts/release_check.exs) that `mix hex.publish` runs.

## Commands

```sh
mix test
mix format
mix test --only real_project                     # CREDO=1.5.0 or CREDO=newest chooses the version
elixir scripts/compare_with_release.exs          # the same as in CI
gh workflow run newest_versions.yml              # release candidates of Elixir, Credo and Ecto
```
