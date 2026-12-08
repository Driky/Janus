defmodule Server.Identity.Domain.Actor do
  @moduledoc """
  Who acts, and where: a Person, acting either outside any Discord server
  (in a direct message) or in one Discord server, with or without admin
  rights there.

  Admin rights are a fact Discord states for one interaction, which the bot
  reads and sends with its request; an actor is built for that request and
  never stored, so a member who loses them in Discord loses them here on
  their next interaction. Outside any server there are none.

  An actor for a role check comes from
  `Server.Identity.resolve_discord_person/1`, which trusts the admin rights
  it is given. The web layer passes them only from the bot's API token,
  through the plug `ServerWeb.RequireBotForDiscordServer`, which every
  controller action whose request body carries a Discord server must run. Other
  contexts must not build an actor from their own input: the role check
  would then answer from rights nobody read from Discord.
  """

  alias Server.Identity.Domain.DiscordServerId
  alias Server.Identity.Domain.PersonId

  @enforce_keys [:person_id, :discord_server_id, :administrator?]
  defstruct [:person_id, :discord_server_id, :administrator?]

  @type t :: %__MODULE__{
          person_id: PersonId.t(),
          discord_server_id: DiscordServerId.t() | nil,
          administrator?: boolean()
        }

  @doc "A Person acting outside any Discord server, as in a direct message."
  @spec outside_server(PersonId.t()) :: t()
  def outside_server(%PersonId{} = person_id),
    do: %__MODULE__{person_id: person_id, discord_server_id: nil, administrator?: false}

  @doc """
  A Person acting in the Discord server `discord_server_id`, holding admin
  rights there when `administrator?` is true.
  """
  @spec in_server(PersonId.t(), DiscordServerId.t(), boolean()) :: t()
  def in_server(%PersonId{} = person_id, %DiscordServerId{} = discord_server_id, administrator?)
      when is_boolean(administrator?),
      do: %__MODULE__{
        person_id: person_id,
        discord_server_id: discord_server_id,
        administrator?: administrator?
      }
end
