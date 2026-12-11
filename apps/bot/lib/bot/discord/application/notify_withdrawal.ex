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

  # The statuses past the point where the event takes a withdrawal: its
  # roster is what it was, and its post was likely closed for quiet.
  @no_longer_open ["took_place", "settling_up"]

  # A page holds at most this many messages, the most Discord gives: a
  # shorter page is the last.
  @page_size 100

  @doc """
  Tells the organizers of the event `event_id` that the Person
  `person_id` withdrew, for the domain event `envelope_id`, with `ports`.
  """
  @spec run(map(), String.t(), String.t(), String.t()) :: {:ok, term()} | {:error, term()}
  def run(%{server: server} = ports, envelope_id, event_id, person_id) do
    case server.get_event(event_id, nil) do
      {:ok, %Event{status: status}} when status in @no_longer_open -> {:ok, :no_longer_open}
      {:ok, %Event{} = event} -> name_participant(ports, envelope_id, event, person_id)
      {:error, :not_found} -> {:ok, :not_published}
    end
  end

  defp name_participant(%{server: server} = ports, envelope_id, event, person_id) do
    case server.get_person_discord_account_and_name(person_id) do
      {:ok, naming} -> still_withdrawn(ports, envelope_id, event, person_id, naming)
      {:error, :not_found} -> {:ok, :no_person}
    end
  end

  # A participant who came back since, by clicking Interested, is no news
  # to the organizers.
  defp still_withdrawn(%{server: server} = ports, envelope_id, event, person_id, naming) do
    case server.get_personal_event_view(event.event_id, person_id) do
      {:ok, %PersonalEventView{participation_status: "withdrawn"}} ->
        notify(ports, envelope_id, event, person_id, naming)

      {:ok, %PersonalEventView{}} ->
        {:ok, :not_withdrawn}

      {:error, :not_found} ->
        {:ok, :not_published}
    end
  end

  defp notify(ports, envelope_id, event, person_id, naming) do
    case WithdrawalNotice.notice(event.organizers, person_id, naming, envelope_id) do
      {:ok, notice, unmentionable} -> post(ports, envelope_id, event, notice, unmentionable)
      {:nobody_to_mention, unmentionable} -> {:ok, {:nobody_to_mention, unmentionable}}
    end
  end

  defp post(
         %{forums: forums, messages: messages},
         envelope_id,
         %Event{forum_post: %EventForumPost{post_id: post_id}},
         notice,
         unmentionable
       ) do
    {:ok, bot_user_id} = forums.bot_user_id()
    search_from = WithdrawalNotice.search_from(envelope_id)

    if posted?(messages, post_id, bot_user_id, envelope_id, search_from) do
      {:ok, {:already_posted, unmentionable}}
    else
      :ok = messages.create_message(post_id, notice)
      {:ok, {:posted, unmentionable}}
    end
  end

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
