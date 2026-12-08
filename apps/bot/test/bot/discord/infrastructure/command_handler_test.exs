defmodule Bot.Discord.Infrastructure.CommandHandlerTest do
  use ExUnit.Case, async: true

  import Mox

  alias Bot.Discord.Infrastructure.CommandHandler
  alias Bot.Discord.Infrastructure.PingCommand

  setup :set_mox_private
  setup :verify_on_exit!

  # The consumer checks its command table with it, so two handlers of one
  # command, which Discord would refuse in the bulk overwrite and the
  # consumer could look only one of up, fail the build. The mock stands
  # for a second handler of /ping.
  test "refuses a command table with two handlers of one command name, naming them" do
    handlers = [PingCommand, Bot.CommandHandlerMock]

    expected_message =
      "Bot.Discord.Infrastructure.PingCommand and Bot.CommandHandlerMock both define " <>
        "the command /ping, so they cannot both be in the command table"

    stub(Bot.CommandHandlerMock, :definition, fn ->
      %{name: "ping", description: "Check that the bot reaches the server", type: 1}
    end)

    assert_raise ArgumentError, expected_message, fn ->
      CommandHandler.ensure_distinct_names!(handlers)
    end
  end
end
