defmodule Server.Identity.Domain.PersonTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Server.Identity.Domain.DiscordAccount
  alias Server.Identity.Domain.DiscordUserId
  alias Server.Identity.Domain.DisplayName
  alias Server.Identity.Domain.Person
  alias Server.Identity.Domain.PersonId

  test "a new Person holds its ID, display name and linked Discord account" do
    person_id = PersonId.new!("01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f")
    display_name = DisplayName.new!("Ada")
    discord_account = DiscordAccount.new(DiscordUserId.new!("80351110224678912"))

    assert {:ok, person} = Person.new(person_id, display_name, [discord_account])

    assert {person.id, person.display_name, person.identities} ==
             {person_id, display_name, [discord_account]}
  end
end
