# Changelog

## [Unreleased]

## [0.5.0] - 2027-01-02
This version finds dangers that were missed before, so migrations that passed the check may now be
reported. Set `skip_older_than_days` to skip the old ones.

### Added
- Config option `skip_older_than_days`, e.g. `skip_older_than_days: 90`. Older migrations are not checked, and
  mix tasks tell how many of them were skipped. The age is taken from the timestamp in the name of a file. If
  `start_after` is set too, the option that checks more migrations is used

### Changed
- Mix tasks and the Credo check suggest `skip_older_than_days` if dangers are found in migrations older than 30
  days. Before only mix tasks suggested `start_after`, if there were at least 10 files with dangers

### Fixed
Dangers that were missed:
- Queries run with a repo that has another name than `Repo`, e.g. `ReadRepo.delete_all(query)`,
  `@repo.query!(sql)`, or a variable, like in `after_transaction(repo)` from Ecto 3.15. Functions like `insert!` and
  `query!` are checked in any module, e.g. `MyApp.DB.insert!(recipe)`, apart from `Map`, `Keyword`, `List` and
  `MapSet`
- Tables, types and options from a module attribute or a variable that is set only once, e.g. `drop @table` or
  `add :author_id, @reference`
- Renamed or dropped tables that are not given directly, e.g. `rename my_table(), to: new_table()` or
  `Enum.each(tables, &drop/1)`
- Functions called with an alias, e.g. `alias Ecto.Migration, as: M` and `M.drop(M.table(:recipes))`
- Too many columns of an index given as `~w(name size color weight)a`
- `json` columns that are arrays or are changed with `modify`

False alarms:
- SQL from a module attribute or a variable is known to be safe, e.g. `query = "SELECT ..."`
- Operations in `after_transaction(repo)` from Ecto 3.15 are not reported as the ones that wait for a locked table,
  e.g. validation of a constraint. The transaction is closed then, so nothing is locked

Other:
- SQL with a very long word outside of apostrophes is checked fast. 20,000 letters took seconds
- Warnings are not shown twice in GitHub Actions with `mix credo --format github`, which is added in Credo 1.8

## [0.4.0] - 2026-12-31
This version finds dangers that were missed before, so migrations that passed the check may now be
reported. Set `start_after` to skip the old ones.

### Added
New dangers:
- Required column without a default added to an existing table, e.g. `add :size, :integer, null: false` or
  `timestamps()`. In Postgres it fails if the table has any rows
- Raw queries, e.g. `repo().query!("UPDATE ...")` or `Ecto.Adapters.SQL.query!(repo(), "UPDATE ...")`. A simple
  `SELECT` that only reads data is not reported
- Indexes that are not created directly, e.g. defined in a variable, a list or a function and then created with
  `create(index)` or `Enum.each(indexes, &create/1)`. Each `index(...)` outside of `down` counts
- Index created or dropped concurrently in the same migration as other changes, e.g. `add` or `create table`. They
  are not rolled back after an error, and then the migration can't be run again
- Constraint validated in the same migration that adds it with `validate: false`, or that changes any table before.
  The table stays locked during the validation then
- Data read after a table is changed in the same migration, e.g. with `repo().all(query)`. The table stays locked
  until the migration ends, so a slow query blocks reads and writes

New options:
- Config option `small_tables`, e.g. `small_tables: [:countries, :currencies]`. Operations that are dangerous
  only because they block a large table for long are not reported for these tables. List only tables that
  are small and won't grow
- In GitHub Actions `mix excellent_migrations.check_safety` shows each warning next to its line of code in a pull
  request. It works automatically. There is also option `--format github`, for containers without the variable
  `GITHUB_ACTIONS`
- Optional check `config_comment_unused`, turned on with config option `enable_checks`: config comment with a type
  that doesn't hide any danger
- Rules for AI tools in `usage-rules.md`, which can be added to `AGENTS.md` with
  [usage_rules](https://hex.pm/packages/usage_rules)

### Changed
- Safe SQL is no longer reported as `raw_sql_executed`: `ALTER TABLE ... VALIDATE CONSTRAINT`, setting timeouts
  and other session settings, `COMMENT ON`, `CREATE EXTENSION`, `CREATE SCHEMA`, `CREATE TYPE`, and a
  simple `SELECT` that only reads data
- `modify` is no longer reported as `column_type_changed` if option `from` shows that the type stays the same, e.g.
  `modify :size, :integer, null: true, from: {:integer, null: false}`
- The second argument of `execute(up, down)` is checked only with `check_down: true`, just like function `down`
- Mix tasks suggest `start_after` if dangers are found in 10 or more files

### Fixed
- In GitHub Actions issues of the Credo check are shown next to lines of code again. Since 0.2.1 their messages
  were too long for action `setup-beam`
- Advice about exclusion constraints. It recommended `validate: false`, which Postgres doesn't support for them
- Operations on a table created in the same migration with `prefix: prefix()` are no longer reported
- Message about columns with a default. It said that old versions of MySQL and MariaDB block writes
- Mix tasks no longer hang in Windows if a project has symbolic links that make a loop

## [0.3.0] - 2026-12-29
### Removed
- Module attribute `@safety_assured`, deprecated since version 0.1.3. Migrations that still have it are
  reported again. Replace it with a config comment that lists types of operations, e.g.
  `# excellent_migrations:safety-assured-for-this-file raw_sql_executed`. Comments don't have `all`, so to
  replace `:all` list all types that are reported, separated with spaces

## [0.2.2] - 2026-12-29
### Added
- Warning about unknown types in config comments, e.g. `index_not_concurently`, with a suggestion of a
  similar one. Such types are ignored, like before. A reason written after a type is reported too, so put it
  in a separate comment above

### Fixed
- Warnings about config comments no longer break output of `mix credo --format json`
- No longer crashing on a word longer than 255 characters in a config comment, e.g. a link

## [0.2.1] - 2026-12-29
Results of checks don't change in this version, only messages.

### Changed
- Messages tell why an operation is dangerous and how to fix it, both in mix tasks and in Credo
- Mix tasks explain each type of danger once and list below it all places where it was found
- Messages in Credo have a link to README too

### Fixed
- Advice in README about removing a `NOT NULL` column and about setting `NOT NULL`. Following it literally
  could make saving rows fail
- README has an example of a backfill that can be run again after an error

## [0.2.0] - 2026-12-29
This version finds dangers that were missed before, so migrations that passed the check may now be
reported. Set `start_after` to skip the old ones.

### Added
- Database is detected from the installed driver. Its engine and version can be set with config
  option `database`, e.g. `database: [engine: :postgres, version: "10"]`
- Optional checks, turned on with config option `enable_checks`:
  - `index_dropped`: index dropped in `up` or `change`
  - `migration_not_reversible`: `up` without `down` or an operation in `change` that Ecto can't reverse
  - `string_column_added`: column with type `:string` instead of `:text`
- Detecting stored generated columns and identity columns added to an existing table
- Detecting `:serial` and `:bigserial` columns added to an existing table
- Config option `migrations_paths` to choose which folders are checked
- Messages printed by mix tasks have a link to the explanation of the danger

### Changed
- Mix tasks print to standard output instead of using `Logger`
- Column with a constant default, e.g. `default: false`, is reported only if the configured database is
  older than Postgres 11, MySQL 8.0.12 or MariaDB 10.3.2
- Indexes and `json` columns are no longer reported in MySQL and MariaDB, apart from indexes on
  expressions in MySQL
- Function `down` is no longer checked. It can be turned on with config option `check_down: true`

### Fixed
- Indexes, check constraints and columns added to a table created in the same function are no longer reported
- Defaults that are the same for all rows, e.g. `fragment("now()")`, are no longer reported as volatile
- Volatile default is no longer reported when modifying a column, because it doesn't change existing rows
- No longer crashing when options are not a literal keyword list, e.g. `create index(:recipes, [:cuisine], opts)`
- Mix tasks print all dangers. Only the first 500 were printed before, because `Logger` drops the rest
- Migrations are found a few times faster in projects with `node_modules`
- Very long migrations no longer crash the mix tasks with a timeout on Erlang 27
- No longer crashing if the value of deprecated `@safety_assured` can't be read, e.g. `@safety_assured @dangers`
- Config comments work after code in the same line and with types separated with commas
- No longer crashing on an incomplete config comment, e.g. `excellent_migrations:safety-assured raw_sql_executed`
- Detect fragment defaults when column operations have additional options or share an alter block
- Operations written as pipelines (e.g. `:recipes |> index([:cuisine]) |> create()`) are now checked
- Detect references added with `add_if_not_exists`
- Detect dangers in functions called with a module name, e.g. `Ecto.Migration.execute("DROP TABLE recipes")`
- Detect records modified with `repo()`, e.g. `repo().insert_all("recipes", rows)`
- Detect default of `timestamps` added to an existing table and SQL executed with `execute_file`
- Detect indexes with many columns added with `create_if_not_exists`
- Detect indexes dropped with a `:mode`, e.g. `drop index(:recipes, [:cuisine]), mode: :cascade`
- Task `excellent_migrations.migrate` checks folders from option `--migrations-path`
- Config option `start_after` can also be a number, which was ignored before. Invalid values raise an error
- Mix tasks check migrations in nested folders, like Ecto and the Credo check do
- Files without a timestamp, e.g. `migrations/helpers.exs`, are no longer checked if `start_after` is set
- Comment `safety-assured-for-next-line` now works above a pipeline spanning multiple lines

## [0.1.10] - 2026-03-07
### Fixed
- Check constraint with `validate: false` is now treated as safe
- Read-only Repo operations (`one`, `all`, `get`, `query`, etc.) are no longer flagged as dangerous

## [0.1.9] - 2025-09-17
### Changed
- Reference (foreign key) detection now correctly skips when `validate: false` option is present (treated as safe)

### Fixed
- Improved reference (foreign key) detection for various syntax patterns (with/without options)
- Always detect column type changes for all `modify` operations

## [0.1.8] - 2024-02-09
### Fixed
- Using `Logger.warning` instead of deprecated `Logger.warn`

## [0.1.7] - 2024-01-18
### Fixed
- Correct exit code
- Choosing the right type when detected lack of disable_ddl_transaction or disable_migration_lock

## [0.1.6] - 2022-11-20
### Added
- Detecting volatile default when adding a column or adding a default

### Fixed
- Detecting index with too many columns

## [0.1.5] - 2022-08-05
### Added
- Handling unique index
- Detecting concurrently added indexes without disable_ddl_transaction nor disable_migration_lock

## [0.1.4] - 2022-07-24
### Fixed
- Handling "if (not) exists" variants of operations

## [0.1.3] - 2021-12-07
### Added
- Safety assured handled with config comments

### Deprecated
- Using module attribute `@safety_assured`

## [0.1.2] - 2021-11-25
### Fixed
- Fixed generating warning messages

## [0.1.1] - 2021-11-19
### Fixed
- Fixed handling index with one column as an atom

## [0.1.0] - 2021-11-18
### Added
- First release!

[Unreleased]: https://github.com/artur-sulej/excellent_migrations/compare/v0.5.0...HEAD
[0.5.0]: https://github.com/artur-sulej/excellent_migrations/compare/v0.4.0...v0.5.0
[0.4.0]: https://github.com/artur-sulej/excellent_migrations/compare/v0.3.0...v0.4.0
[0.3.0]: https://github.com/artur-sulej/excellent_migrations/compare/v0.2.2...v0.3.0
[0.2.2]: https://github.com/artur-sulej/excellent_migrations/compare/v0.2.1...v0.2.2
[0.2.1]: https://github.com/artur-sulej/excellent_migrations/compare/v0.2.0...v0.2.1
[0.2.0]: https://github.com/artur-sulej/excellent_migrations/compare/v0.1.10...v0.2.0
[0.1.10]: https://github.com/artur-sulej/excellent_migrations/compare/v0.1.9...v0.1.10
[0.1.9]: https://github.com/artur-sulej/excellent_migrations/compare/v0.1.8...v0.1.9
[0.1.8]: https://github.com/artur-sulej/excellent_migrations/compare/v0.1.7...v0.1.8
[0.1.7]: https://github.com/artur-sulej/excellent_migrations/compare/v0.1.6...v0.1.7
[0.1.6]: https://github.com/artur-sulej/excellent_migrations/compare/v0.1.5...v0.1.6
[0.1.5]: https://github.com/artur-sulej/excellent_migrations/compare/v0.1.4...v0.1.5
[0.1.4]: https://github.com/artur-sulej/excellent_migrations/compare/v0.1.3...v0.1.4
[0.1.3]: https://github.com/artur-sulej/excellent_migrations/compare/v0.1.2...v0.1.3
[0.1.2]: https://github.com/artur-sulej/excellent_migrations/compare/v0.1.1...v0.1.2
[0.1.1]: https://github.com/artur-sulej/excellent_migrations/compare/v0.1.0...v0.1.1
[0.1.0]: https://github.com/artur-sulej/excellent_migrations/releases/tag/v0.1.0
