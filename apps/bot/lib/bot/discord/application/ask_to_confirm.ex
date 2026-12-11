defmodule Bot.Discord.Application.AskToConfirm do
  @moduledoc """
  Asks everyone Interested in an event whose date was set to confirm.
  """

  alias Bot.Discord.Application.DrawEventPost
  alias Bot.Discord.Domain.ConfirmRequest
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventSchedule

  def run(%{drawn: drawn} = ports, request) do
    {:ok, outcome} = DrawEventPost.run(Map.delete(ports, :drawn), request.event_id)
    drawn.(outcome)

    case ports.server.get_event(request.event_id, nil) do
      {:ok, %Event{status: "scheduled"} = event} ->
        if same_date?(event.schedule, request.schedule),
          do: ask_interested(ports, event, request),
          else: {:ok, :date_moved}

      {:ok, %Event{status: status}} ->
        {:ok, {:not_scheduled, status}}
    end
  end

  defp ask_interested(ports, event, request) do
    {:ok, roster} = ports.server.get_event_roster(request.event_id)

    user_ids =
      for %{status: "interested", discord_user_id: user_id} <- roster,
          user_id != nil,
          do: user_id

    ask(ports, event, request, user_ids)
  end

  # The date the domain event set, as the event has it now.
  defp same_date?(%EventSchedule{} = current, set),
    do:
      DateTime.compare(current.starts_at, set.starts_at) == :eq and
        current.time_zone == set.time_zone and current.duration_minutes == set.duration_minutes

  defp ask(_ports, _event, _request, []), do: {:ok, :nobody_to_ask}

  defp ask(ports, event, request, user_ids) do
    post_id = event.forum_post.post_id
    after_id = ConfirmRequest.lookup_after(request.occurred_at)
    {:ok, posted} = ports.posts.list_messages_after(post_id, after_id)
    asked = ConfirmRequest.asked(posted, request.event_version)

    case Enum.reject(user_ids, &MapSet.member?(asked, &1)) do
      [] -> {:ok, :asked_already}
      to_ask -> post(ports, event, request, to_ask)
    end
  end

  defp post(ports, event, request, user_ids) do
    messages =
      ConfirmRequest.messages(event.event_id, event.schedule, request.event_version, user_ids)

    Enum.each(messages, &(:ok = ports.posts.post_message(event.forum_post.post_id, &1)))
    {:ok, {:asked, length(user_ids)}}
  end
end
