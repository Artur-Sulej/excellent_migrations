defmodule ExcellentMigrations.AddSomethingToVegetables do
  # excellent_migrations:safety-assured-for-this-file raw_sql_executed

  def up do
    execute("ALTER TABLE vegetables ADD COLUMN something integer;")
  end

  def down do
    execute("ALTER TABLE vegetables DROP COLUMN something;")
  end
end
