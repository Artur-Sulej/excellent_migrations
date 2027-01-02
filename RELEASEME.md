# How to release a new version

1. Update the version in `mix.exs`, and in `README.md` in installation and in links in examples.
1. In `CHANGELOG.md` move changes from `Unreleased` to the new version with today's date, and add and update links at the end of the file. The version is a patch if results of checks stay the same, and a minor one if they change.
1. Commit it as `Bump version to 0.X.Y` in a pull request, and get it reviewed. Don't change anything after the review, also not a small thing. If something has to be fixed, all checks and the review are done again.
1. Merge it without a merge commit, and wait until CI passes on `master`.
1. Test it with the newest versions of Elixir, Credo and Ecto:

   ```sh
   gh workflow run newest_versions.yml
   ```

1. Publish it from a clean copy of `master`. This command first runs [a check](scripts/release_check.exs), and doesn't publish anything if any part of CI has not passed for exactly this commit, or if the files are not ready:

   ```sh
   mix hex.publish
   ```

1. Push the tag right away, because messages of the library have links to it:

   ```sh
   git tag v0.X.Y
   git push origin v0.X.Y
   ```

1. Install the new version from Hex in a new project, and check [the docs](https://hexdocs.pm/excellent_migrations). If something is broken, run `mix hex.publish --revert 0.X.Y` in the first hour, or later `mix hex.retire excellent_migrations 0.X.Y invalid --message "..."`, and publish a fixed version.
