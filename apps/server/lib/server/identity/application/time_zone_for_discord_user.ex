defmodule Server.Identity.Application.TimeZoneForDiscordUser do
  @moduledoc """
  The time zone the Person linked to a Discord account remembers, if any.
  It registers nobody: the bot asks before it resolves the member's
  Person, to prefill the form of a new event.
  """

  alias Server.Identity.Domain.DiscordUserId
  alias Server.Identity.Domain.Person

  @doc """
  Runs the use case with `persons`, an implementation of
  `Server.Identity.Domain.PersonRepository`. A value that is no Discord user
  ID names no Person.
  """
  @spec run(module(), term()) :: {:ok, String.t() | nil}
  def run(persons, discord_user_id) do
    with {:ok, user_id} <- DiscordUserId.new(discord_user_id),
         {:ok, %Person{time_zone: %{name: name}}} <- persons.find_by_discord_user_id(user_id) do
      {:ok, name}
    else
      _no_time_zone -> {:ok, nil}
    end
  end
end
