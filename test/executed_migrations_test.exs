defmodule Ecto.Migration do
  # Used instead of the real one. It only remembers SQL, so that it can be compared with reported dangers.
  def execute(function) when is_function(function), do: function.()
  def execute(sql), do: Agent.update(__MODULE__, &[sql | &1])
  def execute(up, _down), do: execute(up)
  def repo, do: ReadRepo
end

defmodule ReadRepo do
  def query!(sql, _params \\ []), do: Ecto.Migration.execute(sql)
end

defmodule ExcellentMigrations.ExecutedMigrationsTest do
  # Generates random migrations that pass SQL around in many ways, and really runs them. If a migration
  # executes a `DELETE`, it has to be reported. It finds dangers that are hidden, because the check reads
  # a wrong value, e.g. from another variable with the same name.
  #
  #     SEED=123 MIGRATIONS=20000 mix test test/executed_migrations_test.exs
  use ExUnit.Case
  import ExUnit.CaptureIO
  alias ExcellentMigrations.DangersDetector

  @safe ~s|"SELECT 1"|
  @dangerous ~s|"DELETE FROM recipes"|

  # There are only two names, so that they are often used more than once
  @names ["a", "sql"]

  @tag timeout: :infinity
  test "each executed DELETE is reported" do
    seed = "SEED" |> System.get_env("1") |> String.to_integer()
    migrations = "MIGRATIONS" |> System.get_env("1000") |> String.to_integer()
    :rand.seed(:exsss, {seed, seed, seed})

    start_supervised!(%{
      id: :sql,
      start: {Agent, :start_link, [fn -> [] end, [name: Ecto.Migration]]}
    })

    # Generated code has unused variables
    capture_io(:stderr, fn ->
      dangerous =
        for number <- 1..migrations,
            source_code = migration(number),
            deletes?(source_code, number) do
          ast = Code.string_to_quoted!(source_code)
          dangers = DangersDetector.detect_dangers(ast, source_code)
          assert dangers != [], "a DELETE is not reported, SEED=#{seed}\n\n#{source_code}"
        end

      # Otherwise it wouldn't test anything
      assert length(dangerous) > migrations / 5
    end)
  end

  defp deletes?(source_code, number) do
    [{module, _binary} | _] = Code.compile_string(source_code)
    module.up()
    :code.purge(module)
    :code.delete(module)
    executed = Agent.get_and_update(Ecto.Migration, &{&1, []})
    assert executed != [], "nothing was executed in migration #{number}\n#{source_code}"
    Enum.any?(executed, &(&1 =~ "DELETE"))
  end

  defp migration(number) do
    name = name()
    statements = statements([name], 2)

    """
    defmodule RandomMigration#{number} do
      import Ecto.Migration
      alias Ecto.Migration, as: M
      @repo ReadRepo
      @sql #{literal()}
      #{random(["", "def not_used, do: @sql\n@sql #{literal()}", put_attribute()])}
      @other #{random([literal(), "@sql", "String.trim(@sql)"])}

      #{if statements =~ "run(", do: run()}

      def up do
        #{name} = #{literal()}
        #{statements}
      end

      # Arguments have another name, because the check doesn't read variables that are set more than once
      defp same(argument), do: argument
      defp from_function(), do: #{literal()}
    end
    """
  end

  defp put_attribute, do: "Module.put_attribute(__MODULE__, :sql, #{literal()})"

  # It uses the same name as variables in `up`
  defp run do
    random([
      "defp run(sql), do: execute(sql)",
      "defmacrop run(value), do: quote(bind_quoted: [sql: value], do: execute(sql))"
    ])
  end

  # Names are variables that are already set. There is only one place that executes SQL, because otherwise
  # a reported one could hide another one that is missed.
  defp statements(names, 0), do: execution(names)

  defp statements(names, depth) do
    name = name()
    inside = fn -> statements([name | names], depth - 1) end

    random([
      "#{name} = #{value(names)}\n#{inside.()}",
      "{#{name}, _} = {#{value(names)}, 1}\n#{inside.()}",
      "[#{name} | _] = [#{value(names)}]\n#{inside.()}",
      "%{key: #{name}} = %{key: #{value(names)}}\n#{inside.()}",
      "for #{name} <- [#{value(names)}, #{value(names)}] do\n#{inside.()}\nend",
      "Enum.each([#{value(names)}], fn #{name} ->\n#{inside.()}\nend)",
      "with {:ok, #{name}} <- {:ok, #{value(names)}} do\n#{inside.()}\nend",
      "case #{value(names)} do\n#{name} ->\n#{inside.()}\nend",
      "if #{name} = #{value(names)} do\n#{inside.()}\nend",
      "destructure([#{name}], [#{value(names)}])\n#{inside.()}"
    ])
  end

  defp execution(names) do
    value = value(names)

    random([
      "execute(#{value})",
      "execute(#{value}, #{literal()})",
      "#{value} |> execute()",
      "M.execute(#{value})",
      "execute(fn -> repo().query!(#{value}) end)",
      "repo().query!(#{value}, [1])",
      "ReadRepo.query!(#{value})",
      "@repo.query!(#{value})",
      "Enum.each([#{value}], &execute/1)",
      "Enum.each([#{value}], &@repo.query!/1)",
      "Enum.each([@sql], &execute/1)",
      "run(#{value})",
      "run(#{value})"
    ])
  end

  # Most of the time it's used directly, because then the check may try to read it
  defp value(names) do
    known = random(names ++ names ++ ["@sql", "@other", "from_function()", literal(), literal()])

    changed =
      random([
        "(#{known} <> \"\")",
        "\"\#{#{known}}\"",
        "same(#{known})",
        "hd([#{known}, #{literal()}])",
        "elem({#{literal()}, #{known}}, 1)",
        "Keyword.get([key: #{known}], :key)",
        "if(String.length(#{known}) > 0, do: #{known}, else: #{literal()})"
      ])

    random([known, known, known, changed])
  end

  defp literal, do: random([@safe, @dangerous])
  defp name, do: random(@names)
  defp random(list), do: Enum.random(list)
end
