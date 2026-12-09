defmodule Server.Identity.Domain.RoleCheckTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Server.Identity.Domain.Actor
  alias Server.Identity.Domain.DiscordServerId
  alias Server.Identity.Domain.PersonId
  alias Server.Identity.Domain.RoleCheck

  @max_snowflake 0xFFFF_FFFF_FFFF_FFFF

  @person_id PersonId.new!("01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f")

  test "treats a member with admin rights in the Discord server as its Discord server admin" do
    server_id = DiscordServerId.new!("1100000000000000001")
    actor = Actor.in_server(@person_id, server_id, true)

    assert RoleCheck.discord_server_admin?(actor, server_id)
  end

  test "does not treat a member without admin rights in the Discord server as its Discord server admin" do
    server_id = DiscordServerId.new!("1100000000000000001")
    actor = Actor.in_server(@person_id, server_id, false)

    refute RoleCheck.discord_server_admin?(actor, server_id)
  end

  # A member acting in a direct message holds no rights in any server.
  test "does not treat a member acting outside any Discord server as a Discord server admin" do
    server_id = DiscordServerId.new!("1100000000000000001")
    actor = Actor.outside_server(@person_id)

    refute RoleCheck.discord_server_admin?(actor, server_id)
  end

  property "never treats admin rights in one Discord server as admin rights in another" do
    check all acting_in <- integer(1..@max_snowflake),
              other <- filter(integer(1..@max_snowflake), &(&1 != acting_in)) do
      acting_in_id = acting_in |> Integer.to_string() |> DiscordServerId.new!()
      other_id = other |> Integer.to_string() |> DiscordServerId.new!()
      actor = Actor.in_server(@person_id, acting_in_id, true)

      refute RoleCheck.discord_server_admin?(actor, other_id)
    end
  end

  test "gives the Discord server admin role to a member with admin rights in the Discord server they act in" do
    server_id = DiscordServerId.new!("1100000000000000001")
    actor = Actor.in_server(@person_id, server_id, true)
    expected_roles = [:discord_server_admin]

    assert RoleCheck.roles(actor) == expected_roles
  end

  for {label, actor} <- [
        {"has no admin rights in the Discord server they act in",
         quote(
           do: Actor.in_server(@person_id, DiscordServerId.new!("1100000000000000001"), false)
         )},
        {"acts outside any Discord server", quote(do: Actor.outside_server(@person_id))}
      ] do
    test "gives no role to a member who #{label}" do
      actor = unquote(actor)
      expected_roles = []

      assert RoleCheck.roles(actor) == expected_roles
    end
  end
end
