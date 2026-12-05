defmodule Server.Repo.Migrations.CreateIdentityPersons do
  use Ecto.Migration

  # The Identity and Access context keeps its tables in a Postgres schema of
  # its own, one schema per module (see Architecture in docs/design.md).
  def up do
    execute "CREATE SCHEMA identity"

    # The ID is a UUIDv7 the server generates before it stores the Person,
    # never one Postgres makes up.
    create table(:persons, prefix: "identity", primary_key: false) do
      add :id, :uuid, primary_key: true
      add :display_name, :text, null: false

      timestamps(type: :utc_datetime_usec)
    end

    # A Discord account links to one Person: its ID, a snowflake held as its
    # decimal string, is the key, so the same account can never be linked
    # twice, and two first interactions at once store one Person.
    create table(:discord_accounts, prefix: "identity", primary_key: false) do
      add :discord_user_id, :text, primary_key: true

      add :person_id, references(:persons, type: :uuid, prefix: "identity", on_delete: :restrict),
        null: false

      timestamps(type: :utc_datetime_usec)
    end

    create index(:discord_accounts, [:person_id], prefix: "identity")
  end

  def down do
    drop table(:discord_accounts, prefix: "identity")
    drop table(:persons, prefix: "identity")
    execute "DROP SCHEMA identity"
  end
end
