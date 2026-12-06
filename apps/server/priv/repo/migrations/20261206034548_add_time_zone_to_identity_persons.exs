defmodule Server.Repo.Migrations.AddTimeZoneToIdentityPersons do
  use Ecto.Migration

  # The IANA time zone a Person lives in, a preference that prefills what
  # asks for a zone, such as the form of a new event. Null until they give
  # one.
  def change do
    alter table(:persons, prefix: "identity") do
      add :time_zone, :text
    end
  end
end
