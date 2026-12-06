defmodule Server.EventPlanning.Application.RecordForumPost do
  @moduledoc """
  Records the forum post the bot created for a published event, completing
  its forum post reference. The first post recorded wins: the same post
  again is a retry and changes nothing, another is refused, and the caller
  then reads the event to learn which post won.

  Nothing reacts to it, so it records no domain event.
  """

  alias Server.EventPlanning.Domain.ChannelId
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventId

  @type input :: %{event_id: String.t(), post_id: String.t()}

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`.
  """
  @spec run(module(), input()) :: {:ok, Event.t()}
  def run(events, input) do
    event_id = EventId.new!(input.event_id)
    post_id = ChannelId.new!(input.post_id)
    :ok = events.record_forum_post(event_id, post_id)
    events.fetch(event_id)
  end
end
