defmodule Bot.Discord.Infrastructure.ServerSentEventsTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Infrastructure.ServerSentEvents

  test "parses a message's id and data" do
    stream = "id: 1\ndata: {\"type\":\"RosterChanged\"}\n\n"
    expected = [{:message, "1", ~s({"type":"RosterChanged"})}]

    {items, _parser} = ServerSentEvents.parse(ServerSentEvents.new(), stream)

    assert items == expected
  end
end
