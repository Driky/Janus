defmodule Bot.Discord.Application.SetUpForum do
  @moduledoc """
  The use case behind `/setup`: a server admin picks a forum, the bot locks
  it so only the bot creates posts and sets tags, then asks the server to
  save it as the Discord server's forum channel.
  """

  alias Bot.Discord.Domain.ForumSetup

  # Discord's channel type for a forum.
  @forum 15

  @typedoc """
  The channel an admin picked, as the interaction resolved it: its ID and
  its guild's, as decimal strings, and its Discord channel type.
  """
  @type request :: %{guild_id: String.t(), channel_id: String.t(), channel_type: integer()}

  @doc """
  Sets up the picked forum through `forums`, an implementation of
  `Bot.Discord.Application.Forums`, and `server`, one of
  `Bot.Discord.Application.Server`, and returns how it went.
  """
  @spec run(module(), module(), request()) :: ForumSetup.outcome()
  def run(_forums, _server, %{channel_id: channel_id, channel_type: channel_type})
      when channel_type != @forum,
      do: {:not_a_forum, channel_id}
end
