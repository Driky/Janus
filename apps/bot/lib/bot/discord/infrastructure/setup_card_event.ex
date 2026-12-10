defmodule Bot.Discord.Infrastructure.SetupCardEvent do
  @moduledoc """
  Reads the event a setup card shows, for the Person who clicked, as
  Refresh does, and as Publish does once the event is no longer a draft.

  It is also the repair path of an event's forum post: when the event is
  published and the server has no post recorded, as when the
  `EventPublished` handler failed for good, it draws the post first
  (`Bot.Discord.Infrastructure.EventPosts`, which races safely with the
  handler), then reads the event again, so the card names the post. A
  draw that fails does not fail the card: it shows the event as read, its
  post on its way, and the failure is logged. Until later handlers touch
  the event, this is how a post the handler could not draw gets drawn.
  The card is private and ephemeral: once the organizer dismissed it or
  reloaded Discord, nothing draws that post until a later domain event
  handler for the event runs, and only the log says so.
  """

  alias Bot.Discord.Application.ReadEvent
  alias Bot.Discord.Application.Server
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Infrastructure.EventPosts

  require Logger

  @doc "The event `event_id` as the Person `person` may see it, its post drawn when missing."
  @spec read(String.t(), Server.resolved_person()) ::
          {:ok, Event.t()} | {:error, Server.read_failure()}
  def read(event_id, person) do
    with {:ok, event} <- ReadEvent.run(server(), event_id, person) do
      case event do
        %Event{forum_post: %EventForumPost{post_id: nil}} -> repair(event, person)
        %Event{forum_post: %EventForumPost{}} -> redraw(event)
        %Event{} -> {:ok, event}
      end
    end
  end

  defp repair(%Event{event_id: event_id} = event, person) do
    case EventPosts.draw(event_id) do
      :ok ->
        ReadEvent.run(server(), event_id, person)

      {:error, failure} ->
        Logger.warning(
          "Drawing the forum post of event #{event_id} from a setup card failed: " <>
            "#{EventPosts.describe(failure)}. The card shows the post on its way."
        )

        {:ok, event}
    end
  end

  defp redraw(%Event{event_id: event_id, forum_post: %EventForumPost{post_id: post_id}} = event) do
    case EventPosts.draw(event_id) do
      :ok ->
        {:ok, event}

      {:error, failure} ->
        Logger.warning(
          "Redrawing the forum post #{post_id} of event #{event_id} from a setup card failed: " <>
            "#{EventPosts.describe(failure)}. The card shows the event as read; another " <>
            "Refresh of the card draws the post again."
        )

        {:ok, event}
    end
  end

  defp server, do: Application.fetch_env!(:bot, :server)
end
