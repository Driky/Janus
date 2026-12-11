defmodule Bot.Discord.Application.PostMessages do
  @moduledoc """
  The port through which the use cases read and post the messages of an
  event's forum post beyond its status card, such as the notice that a
  participant withdrew (`Bot.Discord.Domain.WithdrawalNotice`). The
  infrastructure layer implements it over Discord's REST API. Each call
  returns, on failure, why Discord refused it (see
  `Bot.Discord.Domain.ForumSetup.refusal/0`).
  """

  alias Bot.Discord.Domain.ForumSetup
  alias Bot.Discord.Domain.WithdrawalNotice

  @doc """
  One page of the post's messages posted after the message `after_id`, a
  snowflake (any snowflake will do: Discord compares the IDs), at most
  100, oldest first, with each one's author and the footer of its embed.
  A page shorter than 100 is the last. Discord gives an empty page,
  not a refusal, to a bot without Read Message History in the post,
  which the bot gives itself on the forum (see
  `Bot.Discord.Domain.ForumLock.bot_permissions/0`).
  """
  @callback list_messages_after(post_id :: String.t(), after_id :: String.t()) ::
              {:ok, [WithdrawalNotice.posted_message()]} | {:error, ForumSetup.refusal()}

  @doc """
  Posts `notice` in the post: its text, resolving the mentions it lists
  and no other, so they notify those users alone, and its embed.
  """
  @callback create_message(post_id :: String.t(), WithdrawalNotice.t()) ::
              :ok | {:error, ForumSetup.refusal()}

  @doc """
  Deletes the message `message_id` of the post, such as a duplicate of
  a notice. The bot deletes only its own messages, which takes no
  permission.
  """
  @callback delete_message(post_id :: String.t(), message_id :: String.t()) ::
              :ok | {:error, ForumSetup.refusal()}
end
