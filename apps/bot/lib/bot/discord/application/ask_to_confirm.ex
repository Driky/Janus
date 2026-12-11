defmodule Bot.Discord.Application.AskToConfirm do
  @moduledoc """
  Asks everyone Interested in an event whose date was set to confirm.
  """

  alias Bot.Discord.Application.DrawEventPost
  alias Bot.Discord.Domain.ConfirmRequest

  def run(%{drawn: drawn} = ports, request) do
    {:ok, outcome} = DrawEventPost.run(Map.delete(ports, :drawn), request.event_id)
    drawn.(outcome)

    {:ok, event} = ports.server.get_event(request.event_id, nil)
    {:ok, roster} = ports.server.get_event_roster(request.event_id)

    user_ids =
      for %{status: "interested", discord_user_id: user_id} <- roster,
          user_id != nil,
          do: user_id

    messages =
      ConfirmRequest.messages(event.event_id, event.schedule, request.event_version, user_ids)

    Enum.each(messages, &(:ok = ports.posts.post_message(event.forum_post.post_id, &1)))
    {:ok, {:asked, length(user_ids)}}
  end
end
