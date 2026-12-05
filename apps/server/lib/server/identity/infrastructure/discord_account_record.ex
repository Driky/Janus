defmodule Server.Identity.Infrastructure.DiscordAccountRecord do
  @moduledoc """
  A Discord account linked to a Person, as stored in
  `identity.discord_accounts`, keyed by the Discord user ID.
  """

  use Ecto.Schema

  @schema_prefix "identity"
  @primary_key {:discord_user_id, :string, autogenerate: false}
  @foreign_key_type :binary_id
  @timestamps_opts [type: :utc_datetime_usec]

  schema "discord_accounts" do
    belongs_to :person, Server.Identity.Infrastructure.PersonRecord

    timestamps()
  end
end
