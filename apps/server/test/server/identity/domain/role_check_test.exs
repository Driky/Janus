defmodule Server.Identity.Domain.RoleCheckTest do
  use ExUnit.Case, async: true

  alias Server.Identity.Domain.Actor
  alias Server.Identity.Domain.DiscordServerId
  alias Server.Identity.Domain.PersonId
  alias Server.Identity.Domain.RoleCheck

  @person_id PersonId.new!("01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f")

  test "treats a member with admin rights in the Discord server as its server admin" do
    server_id = DiscordServerId.new!("1100000000000000001")
    actor = Actor.in_server(@person_id, server_id, true)

    assert RoleCheck.server_admin?(actor, server_id)
  end

  test "does not treat a member without admin rights in the Discord server as its server admin" do
    server_id = DiscordServerId.new!("1100000000000000001")
    actor = Actor.in_server(@person_id, server_id, false)

    refute RoleCheck.server_admin?(actor, server_id)
  end
end
