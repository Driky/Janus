defmodule Server.Identity.Application.ResolveDiscordPersonTest do
  use ExUnit.Case, async: true

  import Mox

  alias Server.Identity.Application.ResolveDiscordPerson
  alias Server.Identity.Domain.Actor
  alias Server.Identity.Domain.DiscordAccount
  alias Server.Identity.Domain.DiscordServerId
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

    assert result ==
             {:ok,
              %{
                person: existing,
                created?: false,
                actor: Actor.outside_server(existing.id),
                roles: []
              }}
  end

  # The display name is used only to register a Person, so a name that
  # breaks its rules today does not cost a returning member theirs.
  test "returns the Person already linked to the Discord account for a blank display name" do
    discord_user_id = "80351110224678912"
    blank_display_name = "  "
    existing = person("01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f", "Ada", discord_user_id)

    stub(PersonRepositoryMock, :find_by_discord_user_id, fn _user_id -> {:ok, existing} end)

    result =
      ResolveDiscordPerson.run(PersonRepositoryMock, %{
        discord_user_id: discord_user_id,
        display_name: blank_display_name
      })

    assert result ==
             {:ok,
              %{
                person: existing,
                created?: false,
                actor: Actor.outside_server(existing.id),
                roles: []
              }}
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

    assert result ==
             {:ok,
              %{
                person: expected,
                created?: true,
                actor: Actor.outside_server(expected.id),
                roles: []
              }}
  end

  # Two first interactions of the same member at once (two clicks): both
  # find no Person, and the other one stores its Person first. This one
  # returns that Person instead of an error.
  test "returns the Person another call registered first when both saw none" do
    discord_user_id = "80351110224678912"
    winner = person("01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f", "Ada", discord_user_id)
    loser_id = "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10"

    expect(PersonRepositoryMock, :find_by_discord_user_id, fn _user_id -> {:error, :not_found} end)

    expect(PersonRepositoryMock, :next_id, fn -> PersonId.new!(loser_id) end)
    expect(PersonRepositoryMock, :add, fn _loser -> {:error, :discord_account_taken} end)
    expect(PersonRepositoryMock, :find_by_discord_user_id, fn _user_id -> {:ok, winner} end)

    result =
      ResolveDiscordPerson.run(PersonRepositoryMock, %{
        discord_user_id: discord_user_id,
        display_name: "Ada"
      })

    assert result ==
             {:ok,
              %{
                person: winner,
                created?: false,
                actor: Actor.outside_server(winner.id),
                roles: []
              }}
  end

  # The repository mock expects nothing, so any call to it fails the test.
  test "refuses a Discord user ID that is not a snowflake, naming the field" do
    input = %{discord_user_id: "0123", display_name: "Ada"}

    assert {:error, {:invalid, [:discord_user_id], _message}} =
             ResolveDiscordPerson.run(PersonRepositoryMock, input)
  end

  # Nothing calls the repository to register: neither a new ID nor a write.
  test "refuses a blank display name on first sight, naming the field" do
    input = %{discord_user_id: "80351110224678912", display_name: "  "}

    stub(PersonRepositoryMock, :find_by_discord_user_id, fn _user_id -> {:error, :not_found} end)

    assert {:error, {:invalid, [:display_name], _message}} =
             ResolveDiscordPerson.run(PersonRepositoryMock, input)
  end

  # Discord states the admin right for this interaction; the role check
  # turns it into the role, for the Discord server the member acts in.
  test "returns the Discord server admin role of a member with admin rights in the Discord server they act in" do
    discord_user_id = "80351110224678912"
    discord_server_id = "1100000000000000001"
    existing = person("01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f", "Ada", discord_user_id)
    server = %{discord_server_id: discord_server_id, administrator: true}

    expected_actor =
      Actor.in_server(existing.id, DiscordServerId.new!(discord_server_id), true)

    expected_roles = [:discord_server_admin]

    stub(PersonRepositoryMock, :find_by_discord_user_id, fn _user_id -> {:ok, existing} end)

    result =
      ResolveDiscordPerson.run(PersonRepositoryMock, %{
        discord_user_id: discord_user_id,
        display_name: "Ada",
        server: server
      })

    assert result ==
             {:ok,
              %{person: existing, created?: false, actor: expected_actor, roles: expected_roles}}
  end

  # The API spec's pattern lets a valid ID with a final newline through;
  # the domain refuses it. The repository mock expects nothing, so the
  # request is refused before any lookup.
  test "refuses a Discord server ID that is not a snowflake, naming the field by its path" do
    server = %{discord_server_id: "1100000000000000001\n", administrator: true}
    input = %{discord_user_id: "80351110224678912", display_name: "Ada", server: server}
    expected_field_path = [:server, :discord_server_id]
    expected_message = DiscordServerId.rule()

    assert ResolveDiscordPerson.run(PersonRepositoryMock, input) ==
             {:error, {:invalid, expected_field_path, expected_message}}
  end

  # The web layer's spec cast shields this path, but other contexts call
  # the use case through Server.Identity with maps of their own. The
  # repository mock expects nothing, so the input is refused before any
  # lookup.
  for {label, server} <- [
        {"without admin rights", %{discord_server_id: "1100000000000000001"}},
        {"with admin rights that are not a boolean",
         %{discord_server_id: "1100000000000000001", administrator: "true"}}
      ] do
    test "refuses a Discord server #{label}, naming the admin rights by their path" do
      input = %{
        discord_user_id: "80351110224678912",
        display_name: "Ada",
        server: unquote(Macro.escape(server))
      }

      expected_field_path = [:server, :administrator]

      assert {:error, {:invalid, ^expected_field_path, _message}} =
               ResolveDiscordPerson.run(PersonRepositoryMock, input)
    end
  end

  # As above: a map another context builds may leave the ID out.
  test "refuses a Discord server without its ID, naming the ID by its path" do
    server = %{administrator: true}
    input = %{discord_user_id: "80351110224678912", display_name: "Ada", server: server}
    expected_field_path = [:server, :discord_server_id]
    expected_message = DiscordServerId.rule()

    assert ResolveDiscordPerson.run(PersonRepositoryMock, input) ==
             {:error, {:invalid, expected_field_path, expected_message}}
  end

  # As above: another context may pass the Discord server ID alone.
  test "refuses a Discord server that is not a map of its ID and admin rights, naming it" do
    server = "1100000000000000001"
    input = %{discord_user_id: "80351110224678912", display_name: "Ada", server: server}
    expected_field_path = [:server]

    assert {:error, {:invalid, ^expected_field_path, _message}} =
             ResolveDiscordPerson.run(PersonRepositoryMock, input)
  end

  defp person(person_id, display_name, discord_user_id) do
    discord_account = discord_user_id |> DiscordUserId.new!() |> DiscordAccount.new()

    {:ok, person} =
      Person.new(PersonId.new!(person_id), DisplayName.new!(display_name), [discord_account])

    person
  end
end
