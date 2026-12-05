defmodule Server.IdentityTest do
  use Server.DataCase, async: true

  alias Server.Identity

  test "registers a Person on a Discord account's first sight and finds the same one after" do
    input = %{discord_user_id: "80351110224678912", display_name: "Ada"}

    {:ok, first} = Identity.resolve_discord_person(input)
    {:ok, second} = Identity.resolve_discord_person(input)

    assert {first.created?, second.created?, second.person} == {true, false, first.person}
  end
end
