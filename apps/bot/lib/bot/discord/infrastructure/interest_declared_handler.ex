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
      {:ok, outcome} ->
        log_outcome(event_id, person_id, outcome)

      {:error, failure} = failed ->
        Logger.error(
          "Making Person #{person_id} follow the forum post of event #{event_id} failed: " <>
            "#{EventPosts.describe(failure)}. The event is frozen until it succeeds."
        )

        failed
    end
  end

  def handle_event(_domain_event), do: :ok

  # The Person follows already: the redraw of the card on the
  # RosterChanged recorded after InterestDeclared clears the text. The
  # line names the event and the post, never the member.
  defp log_outcome(event_id, _person_id, {:mention_left, post_id, reason}) do
    Logger.warning(
      "The mention that made a Person follow the forum post #{post_id} of event #{event_id} " <>
        "is left on its status card: Discord refused to edit it away (#{inspect(reason)}). " <>
        "The next redraw of the card, on the change to the roster that follows, clears it."
    )
  end

  defp log_outcome(_event_id, _person_id, :followed), do: :ok

  # Nothing to follow is no failure: the Event is not frozen over it.
  defp log_outcome(event_id, person_id, nothing_to_follow) do
    Logger.info(
      "Person #{person_id}, who declared interest in event #{event_id}, follows nothing: " <>
        "#{why_nothing(nothing_to_follow)}."
    )
  end

  defp why_nothing(:no_discord_account), do: "the Person has no Discord account"
  defp why_nothing(:no_person), do: "no Person has the PersonId any more"
  defp why_nothing(:not_published), do: "the event is not published, or gone"
  defp why_nothing(:cancelled), do: "the event is cancelled, its post closed"
end
