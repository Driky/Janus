defmodule Server.IdentityTest do
  use Server.DataCase, async: true

  import Server.SnowflakeFixture

  alias Server.Identity
  alias Server.Identity.Domain.DiscordServerId

  test "registers a Person on a Discord account's first sight and finds the same one after" do
    input = %{discord_user_id: unique_snowflake(), display_name: "Ada"}

    {:ok, first} = Identity.resolve_discord_person(input)
    {:ok, second} = Identity.resolve_discord_person(input)

    assert {first.created?, second.created?, second.person} == {true, false, first.person}
  end

  # How a later command gates on the role: resolve who acts, then ask.
  test "treats a member who acts with admin rights in the Discord server as its Discord server admin" do
    discord_server_id = "1100000000000000001"
    server = %{discord_server_id: discord_server_id, administrator: true}
    input = %{discord_user_id: unique_snowflake(), display_name: "Ada", server: server}

    {:ok, %{actor: actor}} = Identity.resolve_discord_person(input)

    assert Identity.discord_server_admin?(actor, DiscordServerId.new!(discord_server_id))
  end

  # Every other context names Persons by their PersonId; the web layer
  # asks whether one exists before it acts for them.
  test "knows that a Person it registered exists" do
    input = %{discord_user_id: unique_snowflake(), display_name: "Ada"}
    {:ok, %{person: person}} = Identity.resolve_discord_person(input)

    assert Identity.person_exists?(person.id.value)
  end

  for {label, person_id} <- [
        {"a PersonId no Person has", "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"},
        {"a UUID that is no PersonId", "0193a3b4-7c1e-4d2f-8a9b-0c1d2e3f4a5b"}
      ] do
    test "knows of no Person under #{label}" do
      refute Identity.person_exists?(unquote(person_id))
    end
  end

  # The form of a new event is prefilled from it before the member's
  # Person is resolved, so the lookup registers nobody.
  test "knows no time zone for a Discord account no Person is linked to, registering nobody" do
    discord_user_id = "80351110224678912"

    assert Identity.time_zone_for_discord_user(discord_user_id) == {:ok, nil}
    assert Repo.aggregate(Server.Identity.Infrastructure.PersonRecord, :count) == 0
  end

  test "finds the PersonId of the Person linked to a Discord account" do
    discord_user_id = unique_snowflake()
    input = %{discord_user_id: discord_user_id, display_name: "Ada"}
    {:ok, %{person: person}} = Identity.resolve_discord_person(input)
    expected_person_id = person.id.value

    assert Identity.person_id_for_discord_user(discord_user_id) == {:ok, expected_person_id}
  end

  # Drafting again reads the draft before the member's Person is resolved,
  # so the lookup of who they are registers nobody.
  test "knows no Person for a Discord account no Person is linked to, registering nobody" do
    discord_user_id = "80351110224678912"

    assert Identity.person_id_for_discord_user(discord_user_id) == {:error, :not_found}
    assert Repo.aggregate(Server.Identity.Infrastructure.PersonRecord, :count) == 0
  end

  # A draft's zone becomes its organizer's, to prefill their next form.
  test "remembers the time zone a Person gives, for their Discord account" do
    discord_user_id = unique_snowflake()
    time_zone = "America/New_York"
    input = %{discord_user_id: discord_user_id, display_name: "Ada"}
    {:ok, %{person: person}} = Identity.resolve_discord_person(input)

    :ok = Identity.remember_time_zone(person.id.value, time_zone)

    assert Identity.time_zone_for_discord_user(discord_user_id) == {:ok, time_zone}
  end

  test "refuses to remember a time zone the IANA database does not name" do
    input = %{discord_user_id: unique_snowflake(), display_name: "Ada"}
    {:ok, %{person: person}} = Identity.resolve_discord_person(input)

    assert {:error, {:invalid, :time_zone, _message}} =
             Identity.remember_time_zone(person.id.value, "Europe/Pariss")
  end

  test "remembers no time zone for a PersonId no Person has" do
    person_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"

    assert Identity.remember_time_zone(person_id, "Europe/Paris") == {:error, :not_found}
  end

  # The web layer writes an event's organizers with their display names and
  # Discord accounts, in the order of the event's organizer IDs.
  test "gives the Persons named by PersonIds, in the order asked" do
    {:ok, %{person: ada}} =
      Identity.resolve_discord_person(%{
        discord_user_id: unique_snowflake(),
        display_name: "Ada"
      })

    {:ok, %{person: grace}} =
      Identity.resolve_discord_person(%{
        discord_user_id: unique_snowflake(),
        display_name: "Grace"
      })

    assert Identity.persons([grace.id.value, ada.id.value]) == [grace, ada]
  end

  # The bot makes a Person who declares interest follow the event's post
  # by mentioning their Discord account, which other contexts never hold:
  # they name Persons by PersonId only.
  test "gives the Discord user ID of the Discord account linked to a Person, with their display name" do
    discord_user_id = unique_snowflake()
    input = %{discord_user_id: discord_user_id, display_name: "Ada"}
    {:ok, %{person: person}} = Identity.resolve_discord_person(input)
    expected_account = %{discord_user_id: discord_user_id, display_name: "Ada"}

    assert Identity.discord_account_of_person(person.id.value) == {:ok, expected_account}
  end

  # A merge of two Persons (PersonsMerged) will leave one gone, while
  # other contexts keep the PersonIds they hold.
  for {label, person_id} <- [
        {"a PersonId no Person has", "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"},
        {"a UUID that is no PersonId", "0193a3b4-7c1e-4d2f-8a9b-0c1d2e3f4a5b"}
      ] do
    test "knows no Discord account under #{label}" do
      assert Identity.discord_account_of_person(unquote(person_id)) == {:error, :not_found}
    end
  end
end
