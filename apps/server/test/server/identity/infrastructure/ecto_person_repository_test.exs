defmodule Server.Identity.Infrastructure.EctoPersonRepositoryTest do
  use Server.DataCase, async: true

  alias Server.Identity.Domain.DiscordAccount
  alias Server.Identity.Domain.DiscordUserId
  alias Server.Identity.Domain.DisplayName
  alias Server.Identity.Domain.Person
  alias Server.Identity.Domain.PersonId
  alias Server.Identity.Infrastructure.EctoPersonRepository
  alias Server.Identity.Infrastructure.PersonRecord

  test "finds a stored Person by their Discord account, equal to the one stored" do
    discord_user_id = DiscordUserId.new!("18446744073709551615")
    person = person("01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f", "Ada", discord_user_id)

    :ok = EctoPersonRepository.add(person)

    assert EctoPersonRepository.find_by_discord_user_id(discord_user_id) == {:ok, person}
  end

  # The second of two first interactions that raced: its Person must not
  # stay behind without an identity.
  test "refuses a Person whose Discord account is already linked, storing nothing of them" do
    discord_user_id = DiscordUserId.new!("80351110224678912")
    first = person("01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f", "Ada", discord_user_id)
    second = person("01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10", "Ada", discord_user_id)
    :ok = EctoPersonRepository.add(first)

    result = EctoPersonRepository.add(second)

    assert {result, Repo.get(PersonRecord, second.id.value)} ==
             {{:error, :discord_account_taken}, nil}
  end

  # The version nibble is the first character of the third group, and the
  # RFC 9562 variant puts 8, 9, a or b first in the fourth.
  test "gives new PersonIds that are distinct UUIDv7s" do
    count = 100

    ids = for _ <- 1..count, do: EctoPersonRepository.next_id().value

    assert Enum.all?(
             ids,
             &(&1 =~ ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/)
           )

    assert ids |> Enum.uniq() |> length() == count
  end

  defp person(person_id, display_name, discord_user_id) do
    {:ok, person} =
      Person.new(PersonId.new!(person_id), DisplayName.new!(display_name), [
        DiscordAccount.new(discord_user_id)
      ])

    person
  end
end
