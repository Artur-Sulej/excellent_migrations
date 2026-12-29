defmodule Mix.Tasks.ExcellentMigrations.Migrate do
  @moduledoc """
  Runs `ecto.migrate` task only if no dangerous operations were detected in migrations.

  Otherwise it logs an error for each of them and exits with code 1. Command line options are passed to
  `ecto.migrate`.
  """
  use Mix.Task
  require Logger

  @shortdoc "Runs `ecto.migrate` if migrations are safe"
  def run(args) do
    case ExcellentMigrations.Runner.check_migrations() do
      :safe ->
        Mix.Task.run("ecto.migrate", args)

      {:dangerous, dangers} ->
        Enum.each(dangers, fn danger ->
          danger
          |> ExcellentMigrations.MessageGenerator.build_message()
          |> Logger.error()
        end)

        exit({:shutdown, 1})
    end
  end
end
