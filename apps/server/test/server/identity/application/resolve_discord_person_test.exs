defmodule Server.Identity.Application.ResolveDiscordPersonTest do
  use ExUnit.Case, async: true

  import Mox

  alias Server.Identity.Application.ResolveDiscordPerson
  alias Server.Identity.Domain.DiscordAccount
  alias Server.Identity.Domain.DiscordUserId
  alias Server.Identity.Domain.DisplayName
  alias Server.Identity.Domain.Person
  alias Server.Identity.Domain.PersonId
  alias Server.Identity.PersonRepositoryMock

  setup :verify_on_exit!

  # Renaming is not this use case's job: the name the member has on Discord
  # today does not replace the one the Person was registered with.
  test "returns the Person already linked to the Discord account, unchanged" do
    discord_user_id = "80351110224678912"
    registered_name = "Ada"
    name_on_discord_today = "Ada Lovelace"
    existing = person("01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f", registered_name, discord_user_id)
    expected_user_id = DiscordUserId.new!(discord_user_id)

    expect(PersonRepositoryMock, :find_by_discord_user_id, fn ^expected_user_id ->
      {:ok, existing}
    end)

    result =
      ResolveDiscordPerson.run(PersonRepositoryMock, %{
        discord_user_id: discord_user_id,
        display_name: name_on_discord_today
      })

    assert result == {:ok, %{person: existing, created?: false}}
  end

  test "registers a Person with a new ID, the display name and the Discord account on first sight" do
    discord_user_id = "80351110224678912"
    display_name = "  Ada  "
    new_id = "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
    expected = person(new_id, "Ada", discord_user_id)

    stub(PersonRepositoryMock, :find_by_discord_user_id, fn _user_id -> {:error, :not_found} end)
    expect(PersonRepositoryMock, :next_id, fn -> PersonId.new!(new_id) end)
    expect(PersonRepositoryMock, :add, fn ^expected -> :ok end)

    result =
      ResolveDiscordPerson.run(PersonRepositoryMock, %{
        discord_user_id: discord_user_id,
        display_name: display_name
      })

    assert result == {:ok, %{person: expected, created?: true}}
  end

  # The repository mock expects nothing, so any call to it fails the test.
  for {label, input, field} <- [
        {"a Discord user ID that is not a snowflake",
         %{discord_user_id: "0123", display_name: "Ada"}, :discord_user_id},
        {"a blank display name", %{discord_user_id: "80351110224678912", display_name: "  "},
         :display_name}
      ] do
    test "refuses #{label}, naming the field" do
      input = unquote(Macro.escape(input))
      field = unquote(field)

      assert {:error, {:invalid, ^field, _message}} =
               ResolveDiscordPerson.run(PersonRepositoryMock, input)
    end
  end

  defp person(person_id, display_name, discord_user_id) do
    discord_account = discord_user_id |> DiscordUserId.new!() |> DiscordAccount.new()

    {:ok, person} =
      Person.new(PersonId.new!(person_id), DisplayName.new!(display_name), [discord_account])

    person
  end
end
