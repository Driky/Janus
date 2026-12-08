defmodule Server.EventPlanning.Application.PublishEvent do
  @moduledoc """
  Publishes a draft: the event becomes visible to every reader, and the
  forum channel its Discord server has now becomes the one it is posted
  in, for good. It records `EventPublished` in the same transaction, which
  the bot reads from the domain event stream to create the forum post.

  A publish is refused, recording nothing, in this order: an event the
  acting Person may not see is not found (`:not_found`); one that is not
  a draft is refused as such (`:not_a_draft`), so a second click on a
  published event learns it is published; a draft whose start has passed
  is refused (`:start_passed`), by the rule drafting follows; and a draft
  whose Discord server has no forum channel yet is refused
  (`:no_forum_channel`), the last, so a Discord server admin is never sent
  to run /setup for a draft that could not be published anyway.

  Whether the acting Person exists is not checked here, and this context
  asks the Identity and Access context nothing: the web layer checks the
  Person, and states which Discord server, if any, the role check counts
  them server admin of. Nor does it ask Discord Integration: the forum
  channel comes through the `Server.EventPlanning.Domain.ForumChannels`
  port it is handed.
  """

  alias Server.EventPlanning.Domain.ChannelId
  alias Server.EventPlanning.Domain.DiscordServerId
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId

  @typedoc """
  The event to publish, the acting Person, and the Discord server the
  acting Person is server admin of, as the role check says it for the
  Discord server they act in, or nil.
  """
  @type input :: %{
          event_id: String.t(),
          acting_person_id: String.t(),
          server_admin_of: String.t() | nil
        }

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`, and `forum_channels`, one
  of `Server.EventPlanning.Domain.ForumChannels`, at `now`, the current
  instant.
  """
  @spec run(module(), module(), input(), DateTime.t()) ::
          {:ok, Event.t()}
          | {:error, :not_found | :not_a_draft | :start_passed | :no_forum_channel}
  def run(events, forum_channels, input, now) do
    acting_person_id = PersonId.new!(input.acting_person_id)
    server_admin_of = input.server_admin_of && DiscordServerId.new!(input.server_admin_of)

    with {:ok, event_id} <- event_id(input.event_id),
         {:ok, event} <- events.fetch(event_id),
         :ok <- may_see(event, acting_person_id, server_admin_of),
         # Checked before the forum channel is read: an event published
         # already is not a draft, whatever forum its Discord server has
         # now, and a Discord server admin is never sent to run /setup for a
         # draft whose start has passed.
         :ok <- Event.publishable(event, now),
         {:ok, forum_channel_id} <- forum_channel(forum_channels, event),
         {:ok, published, event_published} <- Event.publish(event, forum_channel_id, now),
         # The repository stores it only while the stored event is a draft:
         # of two publishes racing, the second is refused there.
         :ok <- events.publish(published, [event_published]) do
      {:ok, published}
    end
  end

  # The forum channel its Discord server has now, fixed on the event for
  # good once it is published. Without one, a server admin must run /setup
  # there first.
  defp forum_channel(forum_channels, %Event{discord_server_id: discord_server_id}) do
    case forum_channels.forum_channel(discord_server_id.value) do
      {:ok, forum_channel_id} -> {:ok, ChannelId.new!(forum_channel_id)}
      :none -> {:error, :no_forum_channel}
    end
  end

  # No event has an ID that is no EventId.
  defp event_id(event_id) do
    case EventId.new(event_id) do
      {:ok, event_id} -> {:ok, event_id}
      {:error, {:invalid, _message}} -> {:error, :not_found}
    end
  end

  # A draft is private to its organizers, and a server admin of its
  # Discord server acts as one: anyone else gets what a missing event
  # gets, since telling them apart would reveal the draft.
  defp may_see(%Event{status: :draft} = event, acting_person_id, server_admin_of) do
    if Event.acts_as_organizer?(event, acting_person_id, server_admin_of),
      do: :ok,
      else: {:error, :not_found}
  end

  # Every reader sees a published event: publishing it again is refused
  # as not a draft.
  defp may_see(%Event{}, _acting_person_id, _server_admin_of), do: :ok
end
