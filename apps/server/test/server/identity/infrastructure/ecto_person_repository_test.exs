defmodule Server.Identity.Infrastructure.EctoPersonRepositoryTest do
  use Server.DataCase, async: true

  alias Server.Identity.Domain.DiscordAccount
  alias Server.Identity.Domain.DiscordUserId
  alias Server.Identity.Domain.DisplayName
  alias Server.Identity.Domain.Person
  alias Server.Identity.Domain.PersonId
  alias Server.Identity.Infrastructure.EctoPersonRepository

  test "finds a stored Person by their Discord account, equal to the one stored" do
    discord_user_id = DiscordUserId.new!("18446744073709551615")
    person = person("01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f", "Ada", discord_user_id)

    :ok = EctoPersonRepository.add(person)

    assert EctoPersonRepository.find_by_discord_user_id(discord_user_id) == {:ok, person}
  end

  defp person(person_id, display_name, discord_user_id) do
    {:ok, person} =
      Person.new(PersonId.new!(person_id), DisplayName.new!(display_name), [
        DiscordAccount.new(discord_user_id)
      ])

    person
  end
end
