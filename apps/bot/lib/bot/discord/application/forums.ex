defmodule Bot.Discord.Application.Forums do
  @moduledoc """
  The port through which the use cases read and lock a Discord forum. The
  infrastructure layer implements it over Discord's REST API. Each call
  returns, on failure, why Discord refused it (see
  `Bot.Discord.Domain.ForumSetup.refusal/0`).
  """

  alias Bot.Discord.Domain.Forum
  alias Bot.Discord.Domain.ForumSetup
  alias Bot.Discord.Domain.ForumTag
  alias Bot.Discord.Domain.PermissionOverwrite

  @doc "The forum with the ID given, with its overwrites, tags and flags."
  @callback fetch_forum(forum_id :: String.t()) ::
              {:ok, Forum.t()} | {:error, ForumSetup.refusal()}

  @doc """
  The bot's own Discord user ID, as a decimal string, or
  `:bot_user_unknown` while the bot is still connecting to Discord.
  """
  @callback bot_user_id() :: {:ok, String.t()} | {:error, :bot_user_unknown}

  @doc "Creates or replaces one permission overwrite on the forum, leaving the others."
  @callback put_overwrite(forum_id :: String.t(), PermissionOverwrite.t()) ::
              :ok | {:error, ForumSetup.refusal()}

  @doc "Replaces the forum's tags; a tag with an ID keeps it, one without is created."
  @callback set_tags(forum_id :: String.t(), [ForumTag.t()]) ::
              :ok | {:error, ForumSetup.refusal()}

  @doc "Replaces the forum's channel flags."
  @callback set_flags(forum_id :: String.t(), flags :: non_neg_integer()) ::
              :ok | {:error, ForumSetup.refusal()}
end
