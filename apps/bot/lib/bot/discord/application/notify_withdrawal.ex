defmodule Bot.Discord.Application.NotifyWithdrawal do
  @moduledoc """
  Tells an event's organizers that a participant withdrew from it, by a
  notice posted in the event's forum post that mentions them (see
  `Bot.Discord.Domain.WithdrawalNotice`).
  """

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.PersonalEventView
  alias Bot.Discord.Domain.WithdrawalNotice

  @doc """
  Tells the organizers of the event `event_id` that the Person
  `person_id` withdrew, for the domain event `envelope_id`, with `ports`.
  """
  @spec run(map(), String.t(), String.t(), String.t()) :: {:ok, term()} | {:error, term()}
  def run(%{server: server, forums: forums, messages: messages}, envelope_id, event_id, person_id) do
    {:ok, %Event{forum_post: %EventForumPost{post_id: post_id}} = event} =
      server.get_event(event_id, nil)

    {:ok, naming} = server.get_person_discord_account_and_name(person_id)

    {:ok, %PersonalEventView{participation_status: "withdrawn"}} =
      server.get_personal_event_view(event_id, person_id)

    {:ok, notice, unmentionable} =
      WithdrawalNotice.notice(event.organizers, person_id, naming, envelope_id)

    {:ok, bot_user_id} = forums.bot_user_id()

    if posted?(
         messages,
         post_id,
         bot_user_id,
         envelope_id,
         WithdrawalNotice.search_from(envelope_id)
       ) do
      {:ok, {:already_posted, unmentionable}}
    else
      :ok = messages.create_message(post_id, notice)
      {:ok, {:posted, unmentionable}}
    end
  end

  # A page holds at most this many messages, the most Discord gives: a
  # shorter page is the last.
  @page_size 100

  # Whether the post holds the bot's notice of the domain event among the
  # messages after `after_id`, paging forward from the newest of each full
  # page.
  defp posted?(messages, post_id, bot_user_id, envelope_id, after_id) do
    {:ok, page} = messages.list_messages_after(post_id, after_id)

    cond do
      Enum.any?(page, &WithdrawalNotice.posted?(&1, bot_user_id, envelope_id)) -> true
      length(page) < @page_size -> false
      true -> posted?(messages, post_id, bot_user_id, envelope_id, List.last(page).id)
    end
  end
end
