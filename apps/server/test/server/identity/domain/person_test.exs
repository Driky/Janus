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

  # Stored twice, the account would collide with itself in storage, which
  # reports that as an account another Person holds.
  test "refuses a Person with the same identity linked twice" do
    person_id = PersonId.new!("01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f")
    display_name = DisplayName.new!("Ada")
    discord_account = DiscordAccount.new(DiscordUserId.new!("80351110224678912"))

    assert {:error, {:invariant_violation, _message}} =
             Person.new(person_id, display_name, [discord_account, discord_account])
  end

  # The invariant: at least one identity. Every refusal is for that reason,
  # and only a Person without one is refused.
  property "refuses a Person exactly when it has no identity" do
    person_id = PersonId.new!("01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f")
    display_name = DisplayName.new!("Ada")

    check all identities <- list_of(discord_account(), max_length: 3) do
      refused? =
        match?(
          {:error, {:invariant_violation, _message}},
          Person.new(person_id, display_name, identities)
        )

      assert refused? == (identities == [])
    end
  end

  defp discord_account do
    gen all snowflake <- integer(1..0xFFFF_FFFF_FFFF_FFFF) do
      snowflake |> Integer.to_string() |> DiscordUserId.new!() |> DiscordAccount.new()
    end
  end
end
