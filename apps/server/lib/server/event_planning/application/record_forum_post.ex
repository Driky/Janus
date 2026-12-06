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

  @typedoc "Why it records nothing."
  @type error ::
          :not_found
          | :not_published
          | :another_post_recorded
          | {:invalid, field_path :: [atom(), ...], message :: String.t()}

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`.
  """
  @spec run(module(), input()) ::
          {:ok, Event.t()} | {:error, error()}
  def run(events, input) do
    with {:ok, post_id} <- post_id(input.post_id),
         {:ok, event_id} <- event_id(input.event_id),
         {:ok, event} <- events.fetch(event_id),
         {:ok, _recorded} <- Event.record_forum_post(event, post_id) do
      :ok = events.record_forum_post(event_id, post_id)
      {:ok, stored} = events.fetch(event_id)
      won(stored, post_id)
    end
  end

  defp post_id(post_id) do
    case ChannelId.new(post_id) do
      {:ok, post_id} -> {:ok, post_id}
      {:error, {:invalid, message}} -> {:error, {:invalid, [:post_id], message}}
    end
  end

  # No event has an ID that is no EventId.
  defp event_id(event_id) do
    case EventId.new(event_id) do
      {:ok, event_id} -> {:ok, event_id}
      {:error, {:invalid, _message}} -> {:error, :not_found}
    end
  end

  # The repository keeps the first post stored, even against a record that
  # raced with this one after it read the event: the event read back says
  # which post won.
  defp won(%Event{forum_post: %{post_id: post_id}} = stored, post_id), do: {:ok, stored}
  defp won(%Event{}, _post_id), do: {:error, :another_post_recorded}
end
