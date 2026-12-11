defmodule Bot.Discord.Application.FollowEventPost do
  @moduledoc """
  Makes a Person who declared interest in an event follow its forum post,
  so the mentions and messages posted in it reach them: the status card's
  text is edited to mention them, then edited back (see
  `Bot.Discord.Domain.Following`).
  """

  alias Bot.Discord.Application.DrawEventPost
  alias Bot.Discord.Application.Retry
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.Following

  @doc """
  Makes the Person `person_id` follow the post of the event `event_id`
  with `ports`, those of `Bot.Discord.Application.DrawEventPost`.
  """
  @spec run(DrawEventPost.ports(), String.t(), String.t()) ::
          {:ok,
           :followed
           | {:mention_left, String.t(), term()}
           | :not_published
           | :cancelled
           | :no_person
           | :no_discord_account}
          | {:error,
             {:read_event | :read_discord_account | :mention | :reopen_post, term()}
             | {:post_gone, String.t()}}
  def run(ports, event_id, person_id) do
    case follow_with_retry(ports, event_id, person_id) do
      :draw_post -> draw_then_follow(ports, event_id, person_id)
      result -> result
    end
  end

  # Every handler for an event makes sure its post exists: an event with
  # no post recorded has its whole post drawn, which finds it or creates
  # it and records it, before the Person follows it.
  defp draw_then_follow(ports, event_id, person_id) do
    {:ok, _drawn} = DrawEventPost.run(ports, event_id)
    follow_with_retry(ports, event_id, person_id)
  end

  # A failure that may pass runs the follow once more, whole: every step
  # is idempotent.
  defp follow_with_retry(ports, event_id, person_id) do
    Retry.once(ports, follow(ports, event_id, person_id), fn ->
      follow(ports, event_id, person_id)
    end)
  end

  defp follow(%{server: server} = ports, event_id, person_id) do
    case server.get_event(event_id, nil) do
      {:ok, %Event{status: "cancelled"}} -> {:ok, :cancelled}
      {:ok, %Event{} = event} -> follow_as(ports, event, person_id)
      {:error, :not_found} -> {:ok, :not_published}
      {:error, reason} -> {:error, {:read_event, reason}}
    end
  end

  defp follow_as(%{server: server} = ports, event, person_id) do
    case server.get_person_discord_account(person_id) do
      {:ok, nil} -> {:ok, :no_discord_account}
      {:ok, discord_user_id} -> mention(ports, event, discord_user_id)
      {:error, :not_found} -> {:ok, :no_person}
      {:error, reason} -> {:error, {:read_discord_account, reason}}
    end
  end

  defp mention(_ports, %Event{forum_post: %EventForumPost{post_id: nil}}, _discord_user_id),
    do: :draw_post

  defp mention(
         %{posts: posts},
         %Event{forum_post: %EventForumPost{post_id: post_id}},
         discord_user_id
       ) do
    with :ok <- mentioned(posts, post_id, Following.mention(discord_user_id)) do
      case posts.edit_first_message_text(post_id, Following.cleared()) do
        :ok -> {:ok, :followed}
        # The Person follows already, and the redraw of the card on the
        # RosterChanged recorded after InterestDeclared clears the text.
        {:error, reason} -> {:ok, {:mention_left, post_id, reason}}
      end
    end
  end

  defp mentioned(posts, post_id, mention) do
    case posts.edit_first_message_text(post_id, mention) do
      # Discord closes a post that goes quiet, and refuses to edit a
      # message in it: reopened, its lock left as a moderator set it, then
      # edited once more.
      {:error, :post_closed} ->
        case posts.reopen_closed_post(post_id) do
          :ok -> edited(post_id, posts.edit_first_message_text(post_id, mention))
          # A moderator deleted it since the refused mention.
          {:error, :unknown_channel} -> {:error, {:post_gone, post_id}}
          {:error, reason} -> {:error, {:reopen_post, reason}}
        end

      answer ->
        edited(post_id, answer)
    end
  end

  defp edited(_post_id, :ok), do: :ok

  # A moderator deleted the post, or its status card, which can never be
  # edited again, and no other post can be recorded: nobody can follow it.
  defp edited(post_id, {:error, refusal}) when refusal in [:unknown_channel, :unknown_message],
    do: {:error, {:post_gone, post_id}}

  defp edited(_post_id, {:error, reason}), do: {:error, {:mention, reason}}
end
