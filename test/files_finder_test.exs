defmodule ExcellentMigrations.FilesFinderTest do
  use ExUnit.Case, async: true
  import ExUnit.CaptureLog
  alias ExcellentMigrations.FilesFinder

  @migration "20191026103002_execute_raw_sql.exs"

  describe "get_migrations_paths/1" do
    test "finds migrations in configured folders" do
      expected = Path.wildcard("test/example_migrations/*.exs")
      assert "test/example_migrations/#{@migration}" in expected

      for folder <- [
            "test/example_migrations",
            "./test/example_migrations/",
            "example_migrations",
            Path.expand("test/example_migrations")
          ] do
        assert expected == FilesFinder.get_migrations_paths(migrations_paths: [folder])
      end
    end

    test "finds migrations in nested folders" do
      paths = FilesFinder.get_migrations_paths(migrations_paths: ["test"])
      assert "test/example_migrations/#{@migration}" in paths
    end

    @tag :tmp_dir
    test "by default finds migrations in nested folders", %{tmp_dir: tmp_dir} do
      nested = Path.join(tmp_dir, "migrations/2019")
      File.mkdir_p!(nested)
      File.write!(Path.join(nested, @migration), "")

      path = Path.relative_to_cwd(Path.join(nested, @migration))
      assert path in FilesFinder.get_migrations_paths([])
    end

    test "handles wildcards" do
      expected = Path.wildcard("test/example_migrations/*.exs")

      for folder <- [
            "test/*_migrations",
            "te?t/example_migrations",
            "{test,priv}/{example,other}_migrations",
            "{test/example,priv/other}_migrations",
            "**/example_migrations",
            "test/**/example_migrations",
            "test/example_migrations/**",
            "[^t]est/example_migrations"
          ] do
        # Some of the alternatives don't exist, which is logged
        capture_log(fn ->
          actual = FilesFinder.get_migrations_paths(migrations_paths: [folder])
          assert expected == actual, folder
        end)
      end
    end

    # Windows doesn't allow such names
    @tag :unix
    @tag :tmp_dir
    test "handles special characters in names of top-level folders", %{tmp_dir: tmp_dir} do
      for name <- ["{open", "{{app_name}}", "[slug]", "a*b"] do
        folder = Path.join([tmp_dir, name, "priv/repo/migrations"])
        File.mkdir_p!(folder)
        File.write!(Path.join(folder, @migration), "")
      end

      script = "IO.inspect(length(ExcellentMigrations.FilesFinder.get_migrations_paths([])))"
      ebin = to_string(:code.lib_dir(:excellent_migrations)) <> "/ebin"
      assert {"4\n", 0} == System.cmd("elixir", ["-pa", ebin, "-e", script], cd: tmp_dir)
    end

    test "raises on invalid folders" do
      for folders <- [
            "priv/repo/migrations",
            [],
            ["."],
            ["./"],
            [""],
            [File.cwd!()],
            [:migrations],
            ["test/example_migrations", :migrations],
            ["priv/[z-a]/migrations"],
            ["priv/[**/"],
            ["priv/{repo"]
          ] do
        assert_raise ArgumentError, ~r/invalid :migrations_paths/, fn ->
          FilesFinder.get_migrations_paths(migrations_paths: folders)
        end

        assert_raise ArgumentError, ~r/invalid :migrations_paths/, fn ->
          FilesFinder.relevant_file?("priv/repo/migrations/1_a.exs", migrations_paths: folders)
        end
      end
    end

    test "raises if the only folder is in a dependency, because its files are skipped" do
      assert File.dir?("deps/credo/lib")

      assert_raise ArgumentError, ~r/are in dependencies/, fn ->
        FilesFinder.get_migrations_paths(migrations_paths: ["deps/credo/lib"])
      end
    end

    test "warns if one of folders doesn't exist" do
      log =
        capture_log(fn ->
          config = [migrations_paths: ["test/example_migrations", "priv/typo"]]
          assert [_ | _] = FilesFinder.get_migrations_paths(config)
        end)

      assert log =~ "Folder priv/typo doesn't exist"
      refute log =~ "test/example_migrations"
    end

    test "raises if none of folders exist" do
      for folders <- [["priv/typo", "priv/*/typo"], ["test/example_migrations/#{@migration}"]] do
        assert_raise ArgumentError, ~r/folders don't exist/, fn ->
          FilesFinder.get_migrations_paths(migrations_paths: folders)
        end
      end
    end

    test "accepts a folder without migrations" do
      assert [] == FilesFinder.get_migrations_paths(migrations_paths: [".github/workflows"])
    end

    @tag :tmp_dir
    test "finds migrations in a hidden folder only if it's configured", %{tmp_dir: tmp_dir} do
      folder = tmp_dir |> Path.relative_to_cwd() |> Path.join(".hidden/migrations")
      path = Path.join(folder, @migration)
      File.mkdir_p!(folder)
      File.write!(path, "")

      assert [path] == FilesFinder.get_migrations_paths(migrations_paths: [folder])
      assert [path] == FilesFinder.get_migrations_paths(migrations_paths: [folder <> "/**"])
      refute path in FilesFinder.get_migrations_paths([])
    end

    @tag :tmp_dir
    test "skips folders that can't be read", %{tmp_dir: tmp_dir} do
      [readable, unreadable] =
        for name <- ["a", "b"], do: Path.join(tmp_dir, "#{name}/migrations")

      for folder <- [readable, unreadable] do
        File.mkdir_p!(folder)
        File.write!(Path.join(folder, @migration), "")
      end

      File.chmod!(unreadable, 0o000)
      on_exit(fn -> File.chmod!(unreadable, 0o755) end)

      assert Path.relative_to_cwd(Path.join(readable, @migration)) in FilesFinder.get_migrations_paths(
               []
             )
    end

    @tag :tmp_dir
    test "does not follow symbolic links in a loop", %{tmp_dir: tmp_dir} do
      folder = Path.join(tmp_dir, "loop_test/migrations")
      File.mkdir_p!(folder)
      File.write!(Path.join(folder, @migration), "")
      # In Windows a relative target would be read from the current folder
      File.ln_s!(Path.expand(tmp_dir), Path.join(folder, "loop"))

      for folder <- ["loop_test/migrations", "**/loop_test/migrations"] do
        assert [path] = FilesFinder.get_migrations_paths(migrations_paths: [folder])
        assert String.ends_with?(path, "loop_test/migrations/#{@migration}")
      end
    end

    test "does not match a part of a folder name" do
      config = [migrations_paths: ["migrations"]]
      refute FilesFinder.relevant_file?("test/example_migrations/#{@migration}", config)
    end
  end

  describe "split_paths_from_folders/2" do
    @describetag :tmp_dir

    test "finds files only in given folders, also in dependencies", %{tmp_dir: tmp_dir} do
      [migration, nested, _other] =
        for folder <- ["deps/a/migrations", "deps/a/migrations/nested", "b/deps/a/migrations"] do
          path = Path.join([tmp_dir, folder, @migration])
          path |> Path.dirname() |> File.mkdir_p!()
          File.write!(path, "")
          path
        end

      folder = Path.join(tmp_dir, "deps/a/migrations")
      find = &(&1 |> FilesFinder.split_paths_from_folders(start_after: &2) |> elem(0))

      assert [migration, nested] == find.([folder, folder <> "/"], nil)
      assert [migration, nested] == find.([folder], 20_191_026_103_001)
      assert [] == find.([folder], "20191026103002")
      assert [] == find.([Path.join(tmp_dir, "missing")], nil)
    end
  end

  describe "relevant_file?/2" do
    test "by default accepts files from migrations folders" do
      assert FilesFinder.relevant_file?("priv/repo/migrations/#{@migration}", [])
      assert FilesFinder.relevant_file?("apps/cookbook/priv/repo/migrations/#{@migration}", [])
      refute FilesFinder.relevant_file?("priv/repo/seeds/#{@migration}", [])
    end

    test "accepts only files from configured folders" do
      config = [migrations_paths: ["priv/repo/migrations", "priv/tenants/"]]

      assert FilesFinder.relevant_file?("priv/repo/migrations/#{@migration}", config)
      assert FilesFinder.relevant_file?("priv/repo/migrations/2019/#{@migration}", config)
      assert FilesFinder.relevant_file?("apps/cookbook/priv/tenants/#{@migration}", config)
      refute FilesFinder.relevant_file?("priv/data_migrations/#{@migration}", config)
      refute FilesFinder.relevant_file?("priv/other_repo/migrations/#{@migration}", config)
    end

    test "handles wildcards" do
      config = [migrations_paths: ["apps/*/priv/{repo,tenant}/migrations"]]

      assert FilesFinder.relevant_file?("apps/shop/priv/repo/migrations/#{@migration}", config)
      assert FilesFinder.relevant_file?("apps/shop/priv/tenant/migrations/#{@migration}", config)
      refute FilesFinder.relevant_file?("apps/shop/priv/other/migrations/#{@migration}", config)
      refute FilesFinder.relevant_file?("apps/a/b/priv/repo/migrations/#{@migration}", config)

      config = [migrations_paths: ["priv/a,b/migration[s]"]]
      assert FilesFinder.relevant_file?("priv/a,b/migrations/#{@migration}", config)
      refute FilesFinder.relevant_file?("priv/b/migrations/#{@migration}", config)
    end

    test "matches wildcards the same way as Path.wildcard/1" do
      for {folder, path, expected} <- [
            {"priv/repo/**/migrations", "priv/repo/migrations", true},
            {"priv/repo/**/migrations", "priv/repo/a/b/migrations", true},
            {"priv/**/migrations", "priv/migrations", true},
            {"**/migrations", "migrations", true},
            {"priv/**", "priv/repo", true},
            {"priv/**", "priv", true},
            {"priv/*/migrations", "priv/migrations", false},
            {"priv?a/migrations", "priv/a/migrations", false},
            {"priv/[^r]*/migrations", "priv/repo/migrations", true},
            {"priv/[^r]*/migrations", "priv/tenant/migrations", false},
            {"priv/a.b/migrations", "priv/a_b/migrations", false},
            {"{priv/repo,priv/tenant}/migrations", "priv/repo/migrations", true},
            {"{priv/repo,priv/tenant}/migrations", "priv/tenant/migrations", true},
            {"{priv/repo,priv/tenant}/migrations", "priv/other/migrations", false},
            {"priv/{a,b{1,2}}/migrations", "priv/b2/migrations", true},
            {"priv/{a,b{1,2}}/migrations", "priv/b/migrations", false}
          ] do
        actual = FilesFinder.relevant_file?("#{path}/#{@migration}", migrations_paths: [folder])
        assert expected == actual, "#{folder} #{path}"
      end
    end

    test "rejects paths that are not valid UTF-8" do
      config = [migrations_paths: ["priv/repo/migrations"]]
      refute FilesFinder.relevant_file?("priv/repo/migrations/1_" <> <<255>> <> ".exs", config)
    end

    test "accepts only migrations newer than start_after" do
      for start_after <- ["20191026103001", "20191026", "2019", 20_191_026_103_001] do
        assert relevant_file?(@migration, start_after)
      end

      for start_after <- ["20191026103002", "20191027", "2020", 20_191_026_103_002] do
        refute relevant_file?(@migration, start_after)
      end
    end

    test "ignores empty start_after and raises if it's invalid" do
      for start_after <- [nil, false, ""], do: assert(relevant_file?(@migration, start_after))

      for start_after <- [true, :none, "v2019", ["2019"], ~D[2019-10-26]] do
        assert_raise ArgumentError, ~r/invalid :start_after/, fn ->
          relevant_file?(@migration, start_after)
        end
      end
    end

    test "rejects files without a timestamp if start_after is set" do
      for file <- ["helpers.exs", "helpers_2030.exs", ".formatter.exs"] do
        refute relevant_file?(file, "20191026103001")
        assert relevant_file?(file, nil)
      end
    end

    test "rejects files from dependencies" do
      for config <- [[], [migrations_paths: ["priv/repo/migrations"]]] do
        refute FilesFinder.relevant_file?("deps/oban/priv/repo/migrations/#{@migration}", config)
        refute FilesFinder.relevant_file?("_build/dev/priv/repo/migrations/#{@migration}", config)

        refute FilesFinder.relevant_file?(
                 "a/node_modules/priv/repo/migrations/#{@migration}",
                 config
               )

        refute FilesFinder.relevant_file?(
                 "a/deps/oban/priv/repo/migrations/#{@migration}",
                 config
               )
      end
    end
  end

  defp relevant_file?(file, start_after) do
    FilesFinder.relevant_file?("priv/repo/migrations/#{file}", start_after: start_after)
  end
end

defmodule ExcellentMigrations.FilesFinderCurrentFolderTest do
  # It changes the current folder, so it can't be async
  use ExUnit.Case
  alias ExcellentMigrations.FilesFinder

  @tag :tmp_dir
  test "matches absolute folders after the current folder is changed", %{tmp_dir: tmp_dir} do
    root = File.cd!(tmp_dir, &File.cwd!/0)
    File.mkdir_p!(Path.join(root, "shop/priv/migrations"))
    config = [migrations_paths: [Path.join(root, "shop/priv/migrations")]]
    relevant? = &FilesFinder.relevant_file?(&1, config)

    assert File.cd!(root, fn -> relevant?.("shop/priv/migrations/20191026103002_a.exs") end)

    File.cd!(Path.join(root, "shop"), fn ->
      assert relevant?.("priv/migrations/20191026103002_a.exs")
    end)
  end
end
