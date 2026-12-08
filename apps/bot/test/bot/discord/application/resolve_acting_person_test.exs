defmodule Bot.Discord.Application.ResolveActingPersonTest do
  use ExUnit.Case, async: true

  import Mox

  alias Bot.Discord.Application.ResolveActingPerson
  alias Bot.Discord.Domain.DiscordMember

  setup :set_mox_private
  setup :verify_on_exit!

  test "resolves the acting member's Person through the server" do
    member = %DiscordMember{user_id: "80351110224678912", display_name: "Ada"}
    resolved = %{person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f", created?: true, roles: []}

    expect(Bot.ServerMock, :resolve_person, fn ^member -> {:ok, resolved} end)

    assert ResolveActingPerson.run(Bot.ServerMock, member) == {:ok, resolved}
  end
end
