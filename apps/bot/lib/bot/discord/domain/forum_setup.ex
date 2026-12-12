defmodule Bot.Discord.Domain.ForumSetup do
  @moduledoc """
  The setup of a Discord server's forum channel, which a Discord server
  admin asks for with `/setup`, picking the forum, and the reply the bot
  gives them. The reply names the channel as a mention (`<#id>`), which
  Discord shows as its name, and, when the setup failed, says what to do
  in words a Discord server admin can act on. Running `/setup` again is
  always safe: the lock leaves what is already in place as it is.
  """

  alias Bot.Discord.Domain.ForumLock

  @typedoc """
  The step of the lock Discord refused: reading the forum, writing its
  permission overwrites, its tags or its flags.
  """
  @type step :: :read | :permissions | :tags | :flags

  @typedoc """
  The step of posting the Start here post Discord refused: reading the
  forum, listing its open or its closed posts, deleting another post of
  the bot's, reopening, retitling or editing the message of the post kept,
  creating the post, unpinning another pinned post, or pinning it.
  """
  @type start_here_step ::
          :read
          | :list_open_posts
          | :list_closed_posts
          | :delete
          | :reopen
          | :edit_post
          | :edit_message
          | :create
          | :unpin
          | :pin

  @typedoc """
  Why Discord refused a step: the bot cannot see the channel, lacks a
  permission, the forum already has another post pinned, the message to
  edit or the post no longer exists, the post is closed (Discord refuses
  to edit a message in a closed post), Discord failed for a moment, or
  something else, which the reply does not detail.
  """
  @type refusal ::
          :missing_access
          | :missing_permissions
          | :another_post_pinned
          | :unknown_message
          | :unknown_channel
          | :post_closed
          | {:discord_unavailable, term()}
          | term()

  @typedoc """
  Why the server could not save the locked forum: `:unreachable` when it
  could not be reached, did not answer in time, failed on its side (5xx),
  gave up waiting for the request (408) or limited the bot's rate (429),
  which a rerun can get past;
  `:unauthorized` when it refused the bot's API token;
  `:not_discord_server_admin` when its role check does not count the
  member as a Discord server admin there; `:rejected` when it refused the
  request or answered it in a way the bot does not expect.
  """
  @type server_failure :: :unreachable | :unauthorized | :not_discord_server_admin | :rejected

  @typedoc "How the setup of the forum whose ID it holds went."
  @type outcome ::
          {:locked, forum_id :: String.t(), post_id :: String.t()}
          | {:not_discord_server_admin, forum_id :: String.t()}
          | {:not_a_forum, channel_id :: String.t()}
          | {:too_many_tags, forum_id :: String.t(), tag_count :: pos_integer()}
          | {:too_many_tags_partly_locked, forum_id :: String.t(), tag_count :: pos_integer()}
          | {:still_connecting, forum_id :: String.t()}
          | {:discord_refused, forum_id :: String.t(), step(), refusal()}
          | {:server_failed, forum_id :: String.t(), server_failure()}
          | {:start_here_failed, forum_id :: String.t(), start_here_step(), refusal()}
          | {:start_here_tag_missing, forum_id :: String.t()}
          | :crashed

  @doc "The text the bot replies with for the setup's outcome."
  @spec reply(outcome()) :: String.t()
  def reply({:locked, forum_id, post_id}) do
    "#{mention(forum_id)} is now the forum where I post events. It is locked: only I " <>
      "create posts and set tags; members can still reply, react and follow posts. " <>
      "#{mention(post_id)} is pinned there, with the New event and My to-do list buttons."
  end

  def reply({:not_discord_server_admin, forum_id}),
    do: "Only Discord server admins can run /setup, so I left #{mention(forum_id)} as it was."

  def reply({:not_a_forum, channel_id}),
    do:
      "#{mention(channel_id)} is not a forum channel. Run /setup again and pick a forum channel."

  def reply({:too_many_tags, forum_id, tag_count}) do
    max_tags = ForumLock.max_tags()

    "#{mention(forum_id)} would have #{tag_count} tags once I add mine, and Discord allows " <>
      "#{max_tags}. " <>
      "Delete some of its tags, then run /setup again."
  end

  # Read back after the first writes: the overwrites, the tags with Start
  # here open and the flag are in place, so the forum is partly locked.
  def reply({:too_many_tags_partly_locked, forum_id, tag_count}) do
    max_tags = ForumLock.max_tags()

    "#{mention(forum_id)} is partly locked: its tags changed while I set it up, and it " <>
      "would now have #{tag_count} tags once I add mine, and Discord allows #{max_tags}. " <>
      "Delete some of its tags, then run /setup again."
  end

  def reply({:still_connecting, forum_id}) do
    "I am still connecting to Discord, so I could not set up #{mention(forum_id)}. " <>
      "Try /setup again in a minute."
  end

  def reply({:discord_refused, forum_id, _step, :missing_access}),
    do: "I cannot see #{mention(forum_id)}. Give me View Channel there, then run /setup again."

  # Writing an overwrite takes Manage Roles, and Discord lets the bot
  # allow or deny, in one, only permissions it holds in the server. The
  # lock keeps every bit already on the overwrites it writes, so one
  # someone set for a permission the bot lacks makes Discord refuse too;
  # only a person with Manage Roles can remove it. That second cause could
  # not be reproduced, since only a person can write such an overwrite.
  def reply({:discord_refused, forum_id, :permissions, :missing_permissions}) do
    "Discord would not let me change who may post in #{mention(forum_id)}. Give my role " <>
      "Manage Roles, and View Channel, Send Messages, Send Messages in Threads, Manage " <>
      "Threads, Embed Links and Read Message History, which I give myself there. If my " <>
      "role has them all, a permission overwrite on the forum allows or denies a permission my role lacks: " <>
      "remove that permission from it. Then run /setup again."
  end

  def reply({:discord_refused, forum_id, :read, :missing_permissions}) do
    "Discord would not let me read #{mention(forum_id)}. Give my role View Channel " <>
      "there, then run /setup again."
  end

  # Editing the forum's tags and flags takes Manage Channels.
  def reply({:discord_refused, forum_id, step, :missing_permissions})
      when step in [:tags, :flags] do
    "Discord would not let me edit #{mention(forum_id)}. Give my role Manage Channels, " <>
      "then run /setup again."
  end

  def reply({:discord_refused, forum_id, _step, _refusal}) do
    "Discord refused to set up #{mention(forum_id)}. Run /setup again; if it keeps " <>
      "failing, the bot's log says why."
  end

  def reply({:server_failed, forum_id, :unauthorized}) do
    "#{mention(forum_id)} is locked, but I could not save it as this server's forum: " <>
      "the Janus server refused my API token. Running /setup again will not help; ask " <>
      "whoever runs the bot to check its API token."
  end

  # The bot checks the member's admin rights before locking the forum and
  # sends the same rights, so the server's role check refusing them is not
  # expected; the server gives the same answer to an API token other than
  # the bot's, which the bot's log tells apart.
  def reply({:server_failed, forum_id, :not_discord_server_admin}) do
    "#{mention(forum_id)} is locked, but I could not save it as this server's forum: " <>
      "the Janus server says only Discord server admins can run /setup, and it does not " <>
      "count you as one here. Ask a Discord server admin to run /setup."
  end

  def reply({:server_failed, forum_id, :rejected}) do
    "#{mention(forum_id)} is locked, but I could not save it as this server's forum: " <>
      "the Janus server refused the request or answered it in a way I did not expect. " <>
      "Running /setup again will not help; ask whoever runs the bot, whose log says why."
  end

  def reply({:server_failed, forum_id, :unreachable}) do
    "#{mention(forum_id)} is locked, but I could not save it as this server's forum: " <>
      "the Janus server could not be reached or failed to answer. Run /setup again."
  end

  # The forum is locked and saved by then. A rerun finds the post again,
  # by its owner and tag, so it finishes what this one left.
  def reply({:start_here_failed, forum_id, step, refusal}) do
    "#{mention(forum_id)} is locked and saved as this server's forum, but I could not " <>
      "post or pin its Start here post. #{start_here_fix(step, refusal)} Running /setup " <>
      "again is safe and finishes it."
  end

  # Someone renamed or deleted the Start here tag between the lock and
  # posting; the forum is locked and saved by then, and a rerun puts the tag
  # back.
  def reply({:start_here_tag_missing, forum_id}) do
    "#{mention(forum_id)} is locked and saved as this server's forum, but I could not " <>
      "post or pin its Start here post. Someone renamed or deleted its Start here tag, " <>
      "which /setup puts back. Running /setup again is safe and finishes it."
  end

  def reply(:crashed) do
    "Setup failed because of an error in the bot. Run /setup again; if it keeps failing, " <>
      "the bot's log says why."
  end

  # Listing a forum's closed (archived) posts takes Read Message History,
  # which the bot does not give itself on the forum: a role without it
  # could not grant it. Without it Discord answers Missing Access (50001),
  # as measured, not Missing Permissions, so this comes before the View
  # Channel reply that Missing Access gets at every other step.
  defp start_here_fix(:list_closed_posts, refusal)
       when refusal in [:missing_access, :missing_permissions],
       do: "Give my role Read Message History there, which I need to find its closed posts."

  defp start_here_fix(_step, :missing_access), do: "Give me View Channel there."

  # A forum pins one post. Two setups of one forum at the same moment can
  # each create a post, and the one that pins second is refused; the next
  # /setup keeps the pinned one and deletes the other.
  defp start_here_fix(:pin, :another_post_pinned),
    do: "Another post got pinned there while I set it up, so Discord would not pin mine."

  defp start_here_fix(:read, :missing_permissions), do: "Give my role View Channel there."

  defp start_here_fix(:create, :missing_permissions),
    do: "Give my role Send Messages there, which I need to create the post."

  defp start_here_fix(step, :missing_permissions)
       when step in [:pin, :unpin, :reopen, :delete, :edit_post],
       do:
         "Give my role Manage Threads there, which I need to pin, unpin, reopen or delete " <>
           "posts."

  defp start_here_fix(_step, _refusal), do: "Discord refused, and the bot's log says why."

  defp mention(channel_id), do: "<##{channel_id}>"
end
