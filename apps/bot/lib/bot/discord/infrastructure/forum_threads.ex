defmodule Bot.Discord.Infrastructure.ForumThreads do
  @moduledoc """
  The forum posts port (`Bot.Discord.Application.ForumPosts`) over
  Discord's REST API, through `Bot.Discord.Infrastructure.DiscordApi`. A
  forum post is a thread in the forum; this translates Discord's threads
  into `Bot.Discord.Domain.ForumPost`s, and the buttons of the Start here
  message and of a status card into Discord's components, so no Discord
  type crosses inward. A resolved mention makes its user follow the post,
  so every message it creates or draws resolves none, but the edit of a
  first message's text alone and a notice posted in the post
  (`Bot.Discord.Application.PostMessages`), which resolve the mentions
  they list (see `Bot.Discord.Domain.Following` and
  `Bot.Discord.Domain.WithdrawalNotice`).
  """

  @behaviour Bot.Discord.Application.ForumPosts
  @behaviour Bot.Discord.Application.PostMessages

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Domain.PostMessage
  alias Bot.Discord.Infrastructure.DiscordRefusal
  alias Nostrum.Error.ApiError
  alias Nostrum.Struct.Embed
  alias Nostrum.Struct.Message

  require Logger

  # The most messages Discord gives in one page.
  @page 100

  # Discord's code for a user who is not a member of a thread.
  @unknown_member 10_007

  @impl true
  def list_open_posts(guild_id, forum_id) do
    case discord_api().list_active_guild_threads(String.to_integer(guild_id)) do
      {:ok, %{"threads" => threads}} ->
        {:ok, for(%{"parent_id" => ^forum_id} = thread <- threads, do: to_post(thread))}

      {:error, error} ->
        {:error, DiscordRefusal.from_error(error)}
    end
  end

  @impl true
  def list_closed_posts(forum_id), do: list_closed_posts(String.to_integer(forum_id), nil, [])

  # One page, the newest closed posts: reading the whole archive for a post
  # closed long ago is not worth its requests.
  @impl true
  def list_recent_closed_posts(forum_id) do
    case discord_api().list_public_archived_threads(String.to_integer(forum_id), nil) do
      {:ok, %{"threads" => threads}} -> {:ok, Enum.map(threads, &to_post/1)}
      {:error, error} -> {:error, DiscordRefusal.from_error(error)}
    end
  end

  # Discord answers a page of at most 100, newest archived first, and says
  # whether older ones remain: the next page asks for those archived before
  # the last post of this one. An empty page ends the listing, whatever it
  # says, since it gives no timestamp to go on from, and so does a last
  # post without one, which Discord marks optional: asking with none would
  # get the newest page again, without end.
  defp list_closed_posts(forum_id, before, pages) do
    case discord_api().list_public_archived_threads(forum_id, before) do
      {:ok, %{"threads" => [_ | _] = threads, "has_more" => true}} ->
        list_older_closed_posts(forum_id, threads, pages)

      {:ok, %{"threads" => threads}} ->
        {:ok, closed_posts([threads | pages])}

      {:error, error} ->
        {:error, DiscordRefusal.from_error(error)}
    end
  end

  defp list_older_closed_posts(forum_id, threads, pages) do
    case get_in(List.last(threads), ["thread_metadata", "archive_timestamp"]) do
      nil ->
        Logger.warning(
          "Stopped listing the closed posts of forum #{forum_id}: the last post of a page " <>
            "has no archive timestamp to list older ones from, so older posts are left out."
        )

        {:ok, closed_posts([threads | pages])}

      last_timestamp ->
        list_closed_posts(forum_id, last_timestamp, [threads | pages])
    end
  end

  # The posts of `pages`, which holds the pages listed, the last one first,
  # in the order Discord gave them.
  defp closed_posts(pages),
    do: pages |> Enum.reverse() |> Enum.concat() |> Enum.map(&to_post/1)

  @impl true
  def fetch_post(post_id) do
    case discord_api().fetch_channel(String.to_integer(post_id)) do
      {:ok, thread} -> {:ok, to_post(thread)}
      {:error, error} -> {:error, DiscordRefusal.from_error(error)}
    end
  end

  # A post's first message has the post's ID. Only the footer of its first
  # embed is read, where a status card carries its post marker; a message
  # with no embed, such as the Start here message, has none.
  @impl true
  def fetch_first_message(post_id) do
    id = String.to_integer(post_id)

    case discord_api().fetch_message(id, id) do
      {:ok, %Message{embeds: [%Embed{footer: %Embed.Footer{text: text}} | _more]}} ->
        {:ok, %{footer: text}}

      {:ok, %Message{}} ->
        {:ok, %{footer: nil}}

      {:error, error} ->
        {:error, DiscordRefusal.from_error(error)}
    end
  end

  # Discord gives a page newest first; the caller pages on from the last
  # message, so it is given oldest first.
  @impl Bot.Discord.Application.PostMessages
  def list_messages_after(post_id, after_id) do
    case discord_api().list_messages_after(
           String.to_integer(post_id),
           String.to_integer(after_id),
           @page
         ) do
      {:ok, messages} ->
        {:ok, messages |> Enum.sort_by(& &1.id) |> Enum.map(&posted_message/1)}

      {:error, error} ->
        {:error, DiscordRefusal.from_error(error)}
    end
  end

  # The text resolves the mentions the notice lists, and those alone: a
  # resolved mention notifies its user and makes them follow the post.
  @impl Bot.Discord.Application.PostMessages
  def create_message(post_id, notice) do
    message = %{
      content: notice.content,
      allowed_mentions: resolved(notice.mentions),
      embeds: [%{description: notice.embed.description, footer: %{text: notice.embed.footer}}]
    }

    post_id |> String.to_integer() |> discord_api().create_message(message) |> written()
  end

  # Discord answers a delete with no body, which Nostrum gives as `{:ok}`.
  @impl Bot.Discord.Application.PostMessages
  def delete_message(post_id, message_id) do
    case discord_api().delete_message(String.to_integer(post_id), String.to_integer(message_id)) do
      {:ok} -> :ok
      {:error, error} -> {:error, DiscordRefusal.from_error(error)}
    end
  end

  defp posted_message(%Message{id: id, author: author} = message) do
    %{id: Integer.to_string(id), author_id: Integer.to_string(author.id), footer: footer(message)}
  end

  defp footer(%Message{embeds: [%Embed{footer: %Embed.Footer{text: text}} | _more]}), do: text
  defp footer(%Message{}), do: nil

  # The thread goes to Discord as it takes it, not through Nostrum's
  # message options, so its first message resolves no mention with
  # Discord's own `parse: []`, as an edit of it does (see
  # `edit_first_message/2`).
  @impl true
  def create_post(forum_id, title, tag_ids, message) do
    first_message = Map.put(discord_message(message), :allowed_mentions, %{parse: []})
    thread = %{name: title, applied_tags: tag_ids, message: first_message}

    case discord_api().create_forum_thread(String.to_integer(forum_id), thread) do
      {:ok, %{"id" => post_id}} -> {:ok, post_id}
      {:error, error} -> {:error, DiscordRefusal.from_error(error)}
    end
  end

  @impl true
  def delete_post(post_id),
    do: post_id |> String.to_integer() |> discord_api().delete_channel() |> written()

  # A post's first message has the post's ID. A resolved mention makes its
  # user follow the post, so the message is drawn resolving none, such as
  # a status card's organizers: Nostrum's `:none` is Discord's
  # `parse: []`. Only a follow resolves one (see
  # `edit_first_message_text/2`).
  @impl true
  def edit_first_message(post_id, message) do
    id = String.to_integer(post_id)
    changes = Map.put(discord_message(message), :allowed_mentions, :none)

    id
    |> discord_api().edit_message(id, changes)
    |> written()
  end

  # Only the content and the mentions that resolve in it: the embed and
  # the buttons are left out, so Discord keeps them as they are.
  @impl true
  def edit_first_message_text(post_id, %{content: content, mentions: mentions}) do
    id = String.to_integer(post_id)

    id
    |> discord_api().edit_message(id, %{content: content, allowed_mentions: resolved(mentions)})
    |> written()
  end

  # Nostrum's forms of Discord's allowed mentions: `{:users, ids}` is
  # `users: ids`, and `:none` is `parse: []`, which resolves none.
  defp resolved([]), do: :none
  defp resolved(user_ids), do: {:users, user_ids}

  # A reply resolves exactly the mentions it lists: those it asks are
  # notified, and follow the post.
  @impl true
  def post_message(post_id, message) do
    reply = %{
      content: message.content,
      embeds: [
        %{
          title: message.embed.title,
          fields: Enum.map(message.embed.fields, &%{name: &1.name, value: &1.value}),
          footer: %{text: message.embed.footer}
        }
      ],
      components: [button_row(message.buttons)],
      allowed_mentions: resolved(message.mentions)
    }

    post_id |> String.to_integer() |> discord_api().create_message(reply) |> written()
  end

  # One page of 100, the most Discord gives: the caller decides whether to
  # read on. A message is the bot's own when its author is the bot's user.
  @impl Bot.Discord.Application.ForumPosts
  def read_messages_after(post_id, after_id) do
    case discord_api().bot_user_id() do
      # Before READY: no message can be told the bot's own.
      nil ->
        {:error, :bot_user_unknown}

      bot_user_id ->
        post_id
        |> String.to_integer()
        |> discord_api().list_messages_after(String.to_integer(after_id), @page)
        |> case do
          {:ok, messages} -> {:ok, Enum.map(messages, &to_post_message(&1, bot_user_id))}
          {:error, error} -> {:error, DiscordRefusal.from_error(error)}
        end
    end
  end

  defp to_post_message(%Message{} = message, bot_user_id) do
    %PostMessage{
      id: Integer.to_string(message.id),
      own?: message.author != nil and message.author.id == bot_user_id,
      content: message.content || "",
      footer: footer(message)
    }
  end

  @impl true
  def member_of_post(post_id, user_id) do
    case discord_api().get_thread_member(String.to_integer(post_id), String.to_integer(user_id)) do
      {:ok, _member} -> {:ok, :member}
      # Unknown Member: the user does not follow the post.
      {:error, %ApiError{response: %{code: @unknown_member}}} -> {:ok, :not_member}
      {:error, error} -> {:error, DiscordRefusal.from_error(error)}
    end
  end

  @impl true
  def edit_post(post_id, title, tag_ids),
    do: modify(post_id, %{name: title, applied_tags: tag_ids})

  # Archiving a post unpins it; a locked one only moderators can reopen,
  # which the bot is through Manage Threads.
  @impl true
  def reopen_post(post_id), do: modify(post_id, %{archived: false, locked: false})

  # The bot reopens a locked post too, through Manage Threads, and the lock
  # stays.
  @impl true
  def reopen_closed_post(post_id), do: modify(post_id, %{archived: false})

  @impl true
  def close_and_lock_post(post_id), do: modify(post_id, %{archived: true, locked: true})

  @impl true
  def set_post_flags(post_id, flags), do: modify(post_id, %{flags: flags})

  defp modify(post_id, changes),
    do: post_id |> String.to_integer() |> discord_api().modify_channel(changes) |> written()

  defp written({:ok, _answer}), do: :ok
  defp written({:error, error}), do: {:error, DiscordRefusal.from_error(error)}

  # An embed, such as a status card, with its buttons and no text: an
  # edit to it clears whatever text the message had.
  defp discord_message(%{embed: embed}) do
    %{
      content: "",
      embeds: [
        %{
          title: embed.title,
          description: embed.description,
          fields: Enum.map(embed.fields, &%{name: &1.name, value: &1.value}),
          footer: %{text: embed.footer}
        }
      ],
      components: [button_row(embed.controls)]
    }
  end

  defp discord_message(%{content: content, buttons: buttons}),
    do: %{content: content, components: [button_row(buttons)]}

  # The buttons sit in one action row (component type 1), each a primary
  # (style 1) button (component type 2).
  defp button_row(buttons), do: %{type: 1, components: Enum.map(buttons, &discord_button/1)}

  defp discord_button(%{label: label, button_id: button_id}),
    do: %{type: 2, style: 1, label: label, custom_id: ButtonId.encode(button_id)}

  # Discord's channel object marks a thread's flags, tags and metadata
  # optional: one it leaves out has none, and a post without metadata is
  # neither closed nor locked.
  defp to_post(thread) do
    metadata = Map.get(thread, "thread_metadata", %{})

    %ForumPost{
      id: thread["id"],
      owner_id: thread["owner_id"],
      name: thread["name"],
      applied_tag_ids: Map.get(thread, "applied_tags", []),
      flags: Map.get(thread, "flags", 0),
      archived?: metadata["archived"] == true,
      locked?: metadata["locked"] == true
    }
  end

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
