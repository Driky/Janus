defmodule Server.Identity.Infrastructure.PersonRecord do
  @moduledoc """
  A Person as stored in `identity.persons`. Not the domain's Person:
  `Server.Identity.Infrastructure.EctoPersonRepository` maps between them.
  """

  use Ecto.Schema

  @schema_prefix "identity"
  @primary_key {:id, :binary_id, autogenerate: false}
  @timestamps_opts [type: :utc_datetime_usec]

  schema "persons" do
    field :display_name, :string
    field :time_zone, :string

    has_many :discord_accounts, Server.Identity.Infrastructure.DiscordAccountRecord,
      foreign_key: :person_id

    timestamps()
  end
end
