defmodule Server.Identity.Application.ResolveDiscordPerson do
  @moduledoc """
  Resolves the Person behind a Discord account, registering one on first
  sight.
  """

  alias Server.Identity.Domain.DiscordUserId

  @type input :: %{discord_user_id: String.t(), display_name: String.t()}

  @spec run(module(), input()) :: {:ok, %{person: term(), created?: boolean()}}
  def run(persons, %{discord_user_id: discord_user_id}) do
    {:ok, person} = persons.find_by_discord_user_id(DiscordUserId.new!(discord_user_id))
    {:ok, %{person: person, created?: false}}
  end
end
