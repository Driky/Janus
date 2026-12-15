defmodule Bot.Discord.Application.DirectMessages do
  @moduledoc """
  The port through which the use cases send a Discord user a direct
  message, such as the poll-closed notice
  (`Bot.Discord.Domain.PollClosedNotice`), and read what the bot sent them.
  The infrastructure layer implements it over Discord's REST API. Opening
  a channel and sending in it return, on failure, whether Discord refuses
  it for that user or it failed (`t:failure/0`); reading a channel only
  ever fails, which says nothing of the user.
  """

  alias Bot.Discord.Domain.ForumSetup
  alias Bot.Discord.Domain.PollClosedNotice
  alias Bot.Discord.Domain.PostMessage

  @typedoc """
  Why a call failed: `{:refused, reason}`, Discord answered that it does
  not do it for this user, such as one who blocks direct messages from the
  Discord server, shares none with the bot any more, or deleted their
  account, which no retry gets past; or anything else, which is not about
  the user and a retry may get past, at once or once someone fixed it:
  Discord failing or out of reach, the bot's token revoked, a request
  Discord takes for invalid.
  """
  @type failure :: {:refused, reason :: term()} | term()

  @doc """
  The ID of the direct message channel between the bot and the Discord
  user `user_id`, opened if there is none yet. It shows the user nothing
  until a message is sent in it.
  """
  @callback open_channel(user_id :: String.t()) ::
              {:ok, channel_id :: String.t()} | {:error, failure()}

  @doc "Sends `notice` in the direct message channel `channel_id`, resolving no mention."
  @callback send_notice(channel_id :: String.t(), PollClosedNotice.t()) ::
              :ok | {:error, failure()}

  @doc """
  A page of the channel's messages sent after the message `after_id`, as
  `c:Bot.Discord.Application.ForumPosts.read_messages_after/2` gives a
  post's, with its failures. Reading a direct message channel takes no
  permission.
  """
  @callback read_messages_after(channel_id :: String.t(), after_id :: String.t()) ::
              {:ok, [PostMessage.t()]} | {:error, ForumSetup.refusal() | :bot_user_unknown}
end
