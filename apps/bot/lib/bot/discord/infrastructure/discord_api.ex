defmodule Bot.Discord.Infrastructure.DiscordApi do
  @moduledoc """
  The calls the bot makes to Discord's REST API, and the reads of what
  Nostrum's cache keeps of Discord: the consumer, the button router, the
  button handlers and `ActingMember` all go through it, never through
  Nostrum directly. `NostrumApi` makes them through Nostrum; the tests
  replace it with a mock (see `config/config.exs`), since Nostrum does not
  run in tests.
  """

  alias Nostrum.Struct.ApplicationCommand
  alias Nostrum.Struct.Guild
  alias Nostrum.Struct.Interaction
  alias Nostrum.Struct.Message

  @type commands :: [ApplicationCommand.application_command_map()]
  @type api_error :: {:error, term()}

  @doc """
  The guild as Nostrum's guild cache keeps it, roles and owner included,
  without a request: the gateway's guild events keep it current. Not found
  when the cache does not hold it.
  """
  @callback cached_guild(guild_id :: pos_integer()) :: {:ok, Guild.t()} | {:error, :not_found}

  @doc """
  The guild as Discord's REST API describes it (`GET /guilds/{guild.id}`),
  roles and owner included: for a guild the cache does not hold.
  """
  @callback fetch_guild(guild_id :: pos_integer()) :: {:ok, Guild.t()} | api_error()

  @doc """
  The bot's own application as Discord describes it (`GET
  /applications/@me`), the JSON object decoded with string keys.
  """
  @callback fetch_application() :: {:ok, map()} | api_error()

  @doc "Replaces the application's commands in one guild with `commands`."
  @callback bulk_overwrite_guild_commands(
              application_id :: pos_integer(),
              guild_id :: pos_integer(),
              commands()
            ) :: {:ok, [map()]} | api_error()

  @doc "Replaces the application's global commands with `commands`."
  @callback bulk_overwrite_global_commands(application_id :: pos_integer(), commands()) ::
              {:ok, [map()]} | api_error()

  @doc """
  Answers an interaction for the first time. Discord answers with no body
  (204), or with the created response (200) when asked for it.
  """
  @callback create_interaction_response(Interaction.t(), response :: map()) ::
              {:ok} | {:ok, map()} | api_error()

  @doc "Replaces the answer already given to an interaction."
  @callback edit_interaction_response(Interaction.t(), response :: map()) ::
              {:ok, Message.t()} | api_error()

  @doc """
  Sends a new message in answer to an interaction already answered, such
  as a private notice beside the card a click left as it was (flag 64 makes
  it private).
  """
  @callback create_followup_message(Interaction.t(), message :: map()) ::
              {:ok} | {:ok, Message.t()} | api_error()

  @doc """
  A channel as Discord describes it (`GET /channels/{id}`), the JSON object
  decoded with string keys. Nostrum's channel struct leaves out the
  channel's flags, which the forum lock reads.
  """
  @callback fetch_channel(channel_id :: pos_integer()) :: {:ok, map()} | api_error()

  @doc """
  Creates or replaces one permission overwrite on a channel (`PUT
  /channels/{id}/permissions/{overwrite id}`), leaving its others alone.
  `permission_info` holds the `type`, 0 for a role or 1 for a member, and
  the `allow` and `deny` bits.
  """
  @callback edit_channel_permissions(
              channel_id :: pos_integer(),
              overwrite_id :: pos_integer(),
              permission_info :: map()
            ) :: {:ok} | api_error()

  @doc """
  Changes a channel's settings (`PATCH /channels/{id}`), a forum post's
  included, to those in `changes`, sent as they are. The answer is
  Nostrum's channel struct, which drops a thread's flags and tags, so
  only whether it succeeded is read.
  """
  @callback modify_channel(channel_id :: pos_integer(), changes :: map()) ::
              {:ok, Nostrum.Struct.Channel.t()} | api_error()

  @doc """
  The guild's active threads (`GET /guilds/{id}/threads/active`), a forum's
  open posts among them, the JSON object decoded with string keys:
  `threads`, each a channel with its `parent_id`, `owner_id`, `flags`,
  `applied_tags` and `thread_metadata`, which Nostrum's channel struct
  drops.
  """
  @callback list_active_guild_threads(guild_id :: pos_integer()) :: {:ok, map()} | api_error()

  @doc """
  One page, of at most 100, of a channel's public archived threads, a
  forum's closed posts, newest archived first (`GET
  /channels/{id}/threads/archived/public`), archived before `before`, an
  ISO 8601 timestamp, or the newest page for nil. The JSON object, decoded
  with string keys, holds the `threads` and `has_more`. Discord answers it
  only with Read Message History.
  """
  @callback list_public_archived_threads(channel_id :: pos_integer(), before :: String.t() | nil) ::
              {:ok, map()} | api_error()

  @doc """
  Creates a post in a forum (`POST /channels/{id}/threads`), with its
  `name`, its `applied_tags` and its first `message`, and answers the post,
  a thread channel decoded with string keys. The first message has the
  post's ID.
  """
  @callback create_forum_thread(forum_id :: pos_integer(), thread :: map()) ::
              {:ok, map()} | api_error()

  @doc """
  Changes a message (`PATCH /channels/{channel id}/messages/{message id}`)
  to the `content` and `components` in `changes`.
  """
  @callback edit_message(
              channel_id :: pos_integer(),
              message_id :: pos_integer(),
              changes :: map()
            ) ::
              {:ok, Message.t()} | api_error()

  @doc """
  Posts a message in a channel, such as a reply in a forum post (`POST
  /channels/{channel id}/messages`), its `content`, `embeds`, `components`
  and `allowed_mentions` in Nostrum's forms (`{:users, ids}`, or `:none`).
  """
  @callback create_message(channel_id :: pos_integer(), message :: map()) ::
              {:ok, Message.t()} | api_error()

  @doc """
  The direct message channel between the bot and the Discord user
  `user_id` (`POST /users/@me/channels`): the one there is already, or a
  new one, which shows the user nothing until a message is sent in it.
  `create_message/2` and `list_messages_after/3` take its ID as any
  channel's. Discord answers Cannot send messages to this user (50007) to
  a message sent there to a user who blocks them.
  """
  @callback create_dm(user_id :: pos_integer()) ::
              {:ok, Nostrum.Struct.Channel.t()} | api_error()

  @doc """
  A page of at most `limit` (100 at most) of a channel's messages posted
  after the message `after_id` (`GET /channels/{channel id}/messages?after=`),
  those right after it. In a guild's channel, Discord answers it only with
  Read Message History; a direct message channel takes no permission.
  """
  @callback list_messages_after(
              channel_id :: pos_integer(),
              after_id :: pos_integer(),
              limit :: pos_integer()
            ) :: {:ok, [Message.t()]} | api_error()

  @doc """
  The member `user_id` of a thread, such as a forum post (`GET
  /channels/{thread id}/thread-members/{user id}`): the user follows the
  thread. Discord answers Unknown Member (10007) for a user who does not.
  """
  @callback get_thread_member(thread_id :: pos_integer(), user_id :: pos_integer()) ::
              {:ok, Nostrum.Struct.ThreadMember.t()} | api_error()

  @doc """
  One message of a channel (`GET /channels/{channel id}/messages/{message
  id}`), such as a forum post's first message, which has the post's ID.
  """
  @callback fetch_message(channel_id :: pos_integer(), message_id :: pos_integer()) ::
              {:ok, Message.t()} | api_error()

  @doc """
  Deletes a message of a channel, such as a forum post (`DELETE
  /channels/{channel id}/messages/{message id}`).
  """
  @callback delete_message(channel_id :: pos_integer(), message_id :: pos_integer()) ::
              {:ok} | api_error()

  @doc "Deletes a channel, such as a forum post (`DELETE /channels/{id}`)."
  @callback delete_channel(channel_id :: pos_integer()) ::
              {:ok, Nostrum.Struct.Channel.t()} | api_error()

  @doc """
  The bot's own user ID, from the user Discord sent on READY, or nil
  before READY. Not a REST call: Nostrum keeps that user.
  """
  @callback bot_user_id() :: pos_integer() | nil
end
