defmodule Bot.Discord.Domain.ForumLock do
  @moduledoc """
  The lock that lets only the bot create posts and set tags in a forum,
  while members still reply, react, follow posts and add people to them:
  the settings the spike in `docs/spikes/forum-bot-only-posts.md` found.
  """

  import Bitwise

  alias Bot.Discord.Domain.Forum
  alias Bot.Discord.Domain.ForumTag
  alias Bot.Discord.Domain.PermissionOverwrite

  # SEND_MESSAGES, which in a forum is the permission to create a post.
  @send_messages 1 <<< 11

  # What the bot does in the forum needs these, found by removing one at a
  # time: VIEW_CHANNEL, SEND_MESSAGES, EMBED_LINKS, MANAGE_THREADS and
  # SEND_MESSAGES_IN_THREADS; and READ_MESSAGE_HISTORY, without which
  # Discord answers a listing of a post's messages, or of the forum's
  # closed posts, with none rather than a refusal.
  @bot_permissions 1 <<< 10 ||| @send_messages ||| 1 <<< 14 ||| 1 <<< 16 ||| 1 <<< 34 |||
                     1 <<< 38

  @doc """
  The permissions the bot needs in the forum: View Channel, Send Messages,
  Embed Links, Manage Threads and Send Messages in Threads, and Read
  Message History, on which the withdrawal notice's search for one posted
  already and the lookup of a closed post rely: without it Discord lists
  nothing, so the notice would be posted again on every replay.
  """
  @spec bot_permissions() :: 292_057_861_120
  def bot_permissions, do: @bot_permissions

  # The tag an event post carries for each status of its event, in the
  # forum's order. A draft has no post, and the design names no tag for
  # Took place (an open point of the glossary), so its post keeps the tag
  # it has.
  @status_tags [
    {"gauging_interest", "Gauging interest"},
    {"picking_a_date", "Picking a date"},
    {"scheduled", "Scheduled"},
    {"settling_up", "Settling up"},
    {"done", "Done"},
    {"cancelled", "Cancelled"}
  ]

  @doc """
  The name of the tag an event post carries while its event has the
  status `status`, as the server names it, or `:none` for a status with no
  tag (a draft, which has no post, or Took place, which the design gives
  none).
  """
  @spec status_tag(String.t()) :: {:ok, String.t()} | :none
  def status_tag(status) do
    case List.keyfind(@status_tags, status, 0) do
      {^status, name} -> {:ok, name}
      nil -> :none
    end
  end

  # The one status whose event is never tagged: the design names no tag
  # for Took place, and an event never goes back from it.
  @never_tagged ["took_place"]

  @doc """
  Whether an event that has the status `status` is never tagged: Took
  place has no tag, and its event never goes back to a status that has
  one, so a post it lacks cannot be created in a locked forum, which
  requires a tag on every post, until the event goes on to Done, whose
  tag the archiving's drawing gives it. A draft goes on to a status with a tag,
  and a status the bot does not know may have one in a later bot.
  """
  @spec never_tagged?(String.t()) :: boolean()
  def never_tagged?(status), do: status in @never_tagged

  # The pinned post's tag, the one left open to members until the forum
  # requires a tag.
  @start_here "Start here"

  # The tags the lock puts on the forum: the status tags of event posts,
  # and the pinned post's own, since a forum that requires a tag requires
  # one on every post.
  @tag_names for({_status, name} <- @status_tags, do: name) ++ [@start_here]

  @doc "The name of the Start here post's tag."
  @spec start_here_tag() :: String.t()
  def start_here_tag, do: @start_here

  # REQUIRE_TAG, a channel flag of forums.
  @require_tag 1 <<< 4

  # Discord allows a forum at most this many tags.
  @max_tags 20

  @doc "The most tags Discord allows a forum."
  @spec max_tags() :: 20
  def max_tags, do: @max_tags

  @doc "The channel flag that makes a forum require a tag on every post."
  @spec require_tag() :: 16
  def require_tag, do: @require_tag

  @doc "The Send Messages permission bit, which in a forum lets one create a post."
  @spec send_messages() :: 2048
  def send_messages, do: @send_messages

  @doc """
  The `@everyone` overwrite that keeps members from creating posts: the
  forum's own, or an empty one, with Send Messages denied and not allowed.
  Every other bit stays as the server set it, so a server that hides the
  forum keeps hiding it. `@everyone` is the role whose ID is the guild's.
  """
  @spec everyone_overwrite(Forum.t()) :: PermissionOverwrite.t()
  def everyone_overwrite(%Forum{guild_id: guild_id} = forum) do
    forum
    |> overwrite(guild_id, :role)
    |> denying(@send_messages)
  end

  @doc """
  The bot's own member overwrite in the forum, which gives back the Send
  Messages the `@everyone` overwrite takes away, and pins down the rest of
  what the bot needs there, so a later change to its role cannot break
  the forum. The bot's existing overwrite, if any, keeps every other bit.
  """
  @spec bot_overwrite(Forum.t(), String.t()) :: PermissionOverwrite.t()
  def bot_overwrite(%Forum{} = forum, bot_user_id) do
    forum
    |> overwrite(bot_user_id, :member)
    |> allowing(@bot_permissions)
  end

  @doc """
  The forum's tags once locked: its own tags, in their order, with their
  IDs and emojis, then the bot's tags it lacks. A forum's tag named like
  one of the bot's, whatever its case and the whitespace around it,
  counts as that tag and takes the bot's spelling, keeping its ID and
  emoji, so posts keep it and later code finds it by the bot's name. Every
  one is moderated, the forum's own included, so only the bot and
  moderators set them: with a tag required on every post, one tag members
  could set would let them create posts again.

  Discord allows at most 20 tags. When the forum's own tags leave no room
  for the bot's, the lock is refused with how many tags it would take,
  rather than deleting the forum's own tags, which would take them off
  their posts.
  """
  @spec tags(Forum.t()) ::
          {:ok, [ForumTag.t()]} | {:error, {:too_many_tags, pos_integer()}}
  def tags(%Forum{available_tags: available_tags}) do
    existing = spelled_as_the_bot(available_tags)
    existing_names = MapSet.new(existing, &tag_key(&1.name))

    missing =
      for name <- @tag_names,
          tag_key(name) not in existing_names,
          do: %ForumTag{id: nil, name: name, moderated: false, emoji_id: nil, emoji_name: nil}

    tags = existing ++ missing

    if length(tags) <= @max_tags do
      {:ok, Enum.map(tags, &%{&1 | moderated: true})}
    else
      {:error, {:too_many_tags, length(tags)}}
    end
  end

  @typedoc """
  How the tags and the Require tag flag get locked: on a forum that
  requires no tag yet, the tags with Start here still open to members,
  then the flags, then every tag moderated, since Discord refuses to turn
  on Require tag while every tag is moderated; on one that already
  requires a tag, such as on a rerun, every tag moderated, in one write,
  since Discord keeps the flag then.
  """
  @type tag_lock ::
          {:require_tag, [ForumTag.t()], flags :: non_neg_integer()}
          | {:moderate_tags, [ForumTag.t()]}

  @doc """
  The writes that lock the forum's tags and flags (see `t:tag_lock/0`), or
  the refusal of `tags/1` when the bot's tags do not fit.
  """
  @spec tag_lock(Forum.t()) :: {:ok, tag_lock()} | {:error, {:too_many_tags, pos_integer()}}
  def tag_lock(%Forum{flags: flags} = forum) do
    with {:ok, tags} <- tags(forum) do
      if (flags &&& @require_tag) == @require_tag do
        {:ok, {:moderate_tags, tags}}
      else
        {:ok, {:require_tag, Enum.map(tags, &open_start_here/1), flags(forum)}}
      end
    end
  end

  # Tag names are matched whatever their case and surrounding whitespace, so
  # a tag someone named "done " counts as Done.
  defp tag_key(name), do: name |> String.trim() |> String.downcase()

  # A tag named like one of the bot's takes the bot's spelling, unless a tag
  # already has it, one of the forum's own or one renamed before it: two
  # tags of one name could be refused.
  defp spelled_as_the_bot(tags) do
    taken = MapSet.new(tags, & &1.name)

    {spelled, _taken} =
      Enum.map_reduce(tags, taken, fn %ForumTag{name: name} = tag, taken ->
        case Enum.find(@tag_names, &(tag_key(&1) == tag_key(name))) do
          nil -> {tag, taken}
          bot_name -> spelled_unless_taken(tag, bot_name, taken)
        end
      end)

    spelled
  end

  defp spelled_unless_taken(tag, bot_name, taken) do
    if bot_name in taken,
      do: {tag, taken},
      else: {%{tag | name: bot_name}, MapSet.put(taken, bot_name)}
  end

  defp open_start_here(%ForumTag{name: name} = tag),
    do: %{tag | moderated: tag_key(name) != tag_key(@start_here)}

  @doc """
  The forum's flags once locked: its own, plus Require tag. With every tag
  moderated, that locks post creation a second time, should someone allow
  Send Messages again.
  """
  @spec flags(Forum.t()) :: non_neg_integer()
  def flags(%Forum{flags: flags}), do: flags ||| @require_tag

  defp overwrite(%Forum{permission_overwrites: overwrites}, id, type) do
    Enum.find(overwrites, %PermissionOverwrite{id: id, type: type, allow: 0, deny: 0}, fn
      %PermissionOverwrite{id: ^id, type: ^type} -> true
      _other -> false
    end)
  end

  defp allowing(%PermissionOverwrite{} = overwrite, bits),
    do: %{overwrite | allow: overwrite.allow ||| bits, deny: overwrite.deny &&& bnot(bits)}

  defp denying(%PermissionOverwrite{} = overwrite, bits),
    do: %{overwrite | allow: overwrite.allow &&& bnot(bits), deny: overwrite.deny ||| bits}
end
