defmodule Bot.Discord.Infrastructure.InterestDeclaredHandler do
  @moduledoc """
  The handler of `InterestDeclared`: a Person declared interest in an
  event, so the bot makes them follow the event's forum post
  (`Bot.Discord.Application.FollowEventPost`, run by
  `Bot.Discord.Infrastructure.EventPosts`). Every other domain event is
  left alone.
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Infrastructure.EventPosts
  alias Janus.Client.InterestDeclared

  require Logger

  @impl true
  def critical?, do: true

  @impl true
  def handle_event(%InterestDeclared{data: %{event_id: event_id, person_id: person_id}}) do
    case EventPosts.follow(event_id, person_id) do
      {:ok, _outcome} ->
        :ok

      {:error, failure} = failed ->
        Logger.error(
          "Making Person #{person_id} follow the forum post of event #{event_id} failed: " <>
            "#{EventPosts.describe(failure)}. The event is frozen until it succeeds."
        )

        failed
    end
  end

  def handle_event(_domain_event), do: :ok
end
