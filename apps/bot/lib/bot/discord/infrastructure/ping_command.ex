defmodule Bot.Discord.Infrastructure.PingCommand do
  @moduledoc """
  The handler of the `/ping` slash command, which checks that the bot
  reaches the server. It acknowledges the command with a deferred private
  response, since the server may take up to the ping's timeout and Discord
  drops an interaction not answered within 3 seconds, then, once the
  acting Person is resolved, pings the server and edits that response into
  the reply through `Bot.Discord.Infrastructure.PingReply`.
  """

  @behaviour Bot.Discord.Infrastructure.CommandHandler

  alias Bot.Discord.Infrastructure.CommandHandler
  alias Bot.Discord.Infrastructure.PingReply

  @definition %{
    name: "ping",
    description: "Check that the bot reaches the server",
    type: 1
  }

  @impl CommandHandler
  def definition, do: @definition

  # The server may take up to the ping's timeout.
  @impl CommandHandler
  def acknowledgement(_interaction),
    do: {:answer_later, CommandHandler.deferred_private_response()}

  # The ping works without the member's Person, so the reply does not
  # depend on how resolving it went.
  @impl CommandHandler
  def handle(interaction, _resolution),
    do: PingReply.ping_and_edit(interaction, "/ping interaction")
end
