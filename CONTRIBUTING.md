# Contributing

Bug reports, ideas and pull requests are welcome. For a bigger change, open an [issue](https://github.com/Artur-Sulej/excellent_migrations/issues) first, so that you don't work on something that won't be merged.

## Reporting a wrong result

If a safe operation is reported, or a dangerous one is not, open an issue with:

- the migration, or its smallest part that shows the problem
- your database with its version, and the version of `excellent_migrations`
- your `config :excellent_migrations`, if you have any

## Pull requests

- Make one change per pull request, in small commits.
- Add tests that fail without your change.
- Run `mix format` and `mix test`.
- In the description say what was wrong and how you tested it, e.g. on which database and version.
- If users will notice the change, add a line to `CHANGELOG.md`. Don't change the version, because it's done during a release.

## Using AI tools

You can use AI tools, also for most of the work. It's still your change, so:

- Read and understand all of it before you send it. You should be able to answer questions about it yourself.
- Check on a real database what an operation blocks. AI tools can sound sure about it and be wrong, and people trust this library with their production data.
- Report only problems that you reproduced yourself.
- Remove what isn't needed: changes that nobody asked for, extra options, and long generated descriptions.
- Don't add AI tools as co-authors of commits.

Issues and pull requests that nobody checked before sending may be closed without a review.

Most AI tools read [`AGENTS.md`](AGENTS.md) on their own. It has rules for changing this library, and a list of what to check before a change is ready. It's useful for people too.

## Running tests

```sh
mix deps.get
mix test
mix format
```

CI also tests the built package in a new project with real Credo and Ecto, and compares results with the last release on migrations from public projects. You can do the same:

```sh
mix test --only real_project
elixir scripts/compare_with_release.exs
```

You don't need a database, because the library only reads code of migrations. Tests run on Elixir 1.11 and newer, also in Windows, so don't use functions that were added to Elixir later.

## How it works

1. [`FilesFinder`](lib/files_finder.ex) finds migrations. The Credo check gets them from Credo.
1. [`DangersDetector`](lib/dangers_detector.ex) gets AST and source code of one migration, and calls the parsers.
1. [`AstParser`](lib/ast_parser.ex) finds dangers in single operations. Other parsers look at a whole migration, e.g. [`IndexParser`](lib/index_parser.ex).
1. [`DatabaseConfig`](lib/database_config.ex) removes dangers that don't apply to the database, and [`DangersFilter`](lib/dangers_filter.ex) removes the ones hidden with config comments.
1. [`MessageGenerator`](lib/message_generator.ex) prints the rest, with explanations from [`DangerExplanations`](lib/danger_explanations.ex).

## Adding a check

1. Try the operation on a real database with a few rows, and see what it blocks. In Postgres you can read `pg_locks` before the transaction ends. In MySQL and MariaDB add `LOCK=NONE` to `ALTER TABLE`, and it fails if writes would be blocked.
1. Detect it in one of the parsers.
1. Add its type to `DangersDetector` and `DangerExplanations`, with a reason and a fix.
1. If it's a danger only in some databases, add it to `DatabaseConfig`.
1. In `README.md` add a section with a BAD and a GOOD example, and add the type to the list of operation types. Tests check that the BAD example is reported and the GOOD one is not.
1. Add it to `test/ways_of_writing_test.exs`, which checks that it's found in all ways of writing it.
1. Add a line to `CHANGELOG.md`.

A false alarm costs people time too, so test also similar code that is safe.
