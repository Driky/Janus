defmodule Bot.Discord.Infrastructure.FollowLog do
  @moduledoc """
  What the log says of a follow of an event's post that a Person's RSVP
  asked for (`Bot.Discord.Infrastructure.EventPosts.follow/2`), once for
  every handler that runs one: the `InterestDeclared` handler and the
  `AttendanceConfirmed` handler. `answer` says, in words, what the Person
  did, such as `"declared interest in"`. The lines name the event and the
  post, and the Person by PersonId alone, never by any name.

  A failed follow is logged as an error and returned, so the dispatcher
  freezes the Event; every other outcome is no failure and returns `:ok`.
  """

  alias Bot.Discord.Application.FollowEventPost
  alias Bot.Discord.Infrastructure.EventPosts

  require Logger

  @doc """
  Logs how the follow of the post of the event `event_id` by the Person
  `person_id`, who `answer` the event, went, and returns what the handler
  returns.
  """
  @spec logged(
          {:ok, FollowEventPost.outcome()} | {:error, FollowEventPost.failure()},
          String.t(),
          String.t(),
          String.t()
        ) :: :ok | {:error, FollowEventPost.failure()}
  def logged({:ok, outcome}, event_id, person_id, answer),
    do: log_outcome(event_id, person_id, answer, outcome)

  def logged({:error, failure} = failed, event_id, person_id, _answer) do
    Logger.error(
      "Making Person #{person_id} follow the forum post of event #{event_id} failed: " <>
        "#{EventPosts.describe_follow(failure)}. The event is frozen until it succeeds."
    )

    failed
  end

  # The Person follows already: the redraw of the card on the
  # RosterChanged recorded after the answer clears the text. The line
  # names the event and the post, never the member.
  defp log_outcome(event_id, _person_id, _answer, {:mention_left, post_id, reason}) do
    Logger.warning(
      "The mention that made a Person follow the forum post #{post_id} of event #{event_id} " <>
        "is left on its status card: Discord refused to edit it away (#{inspect(reason)}). " <>
        "The next redraw of the card, on the change to the roster that follows, clears it."
    )
  end

  defp log_outcome(_event_id, _person_id, _answer, :followed), do: :ok
  defp log_outcome(_event_id, _person_id, _answer, :follows_already), do: :ok

  # Nobody can follow a post a moderator deleted, now or on a retry, so
  # the event is not frozen over it.
  defp log_outcome(event_id, person_id, answer, {:post_gone, post_id}) do
    Logger.warning(
      "Person #{person_id}, who #{answer} event #{event_id}, cannot follow its " <>
        "forum post #{post_id}: the post is gone from Discord (a moderator deleted it or its " <>
        "status card), and no other post can be recorded for the event."
    )
  end

  # Nothing to follow is no failure: the Event is not frozen over it.
  # Closing a cancelled or done event's post is the EventCancelled or
  # EventArchived handler's job: the follow, which did not reopen it, logs
  # and moves on.
  defp log_outcome(event_id, _person_id, _answer, {:cancelled_post_not_closed, post_id, failure}) do
    Logger.warning(
      "Event #{event_id} is cancelled or done, and its forum post #{post_id} may be left " <>
        "open: " <>
        "#{EventPosts.describe(failure)}. The organizer's Refresh on the setup card draws it " <>
        "again, which closes and locks it."
    )
  end

  defp log_outcome(event_id, person_id, answer, nothing_to_follow) do
    Logger.info(
      "Person #{person_id}, who #{answer} event #{event_id}, follows nothing: " <>
        "#{why_nothing(nothing_to_follow)}."
    )
  end

  defp why_nothing(:no_discord_account), do: "the Person has no Discord account"
  defp why_nothing(:no_person), do: "no Person has the PersonId any more"
  defp why_nothing(:not_published), do: "the event is not published, or gone"
  defp why_nothing(:cancelled), do: "the event is cancelled, its post closed"

  defp why_nothing(:not_on_roster), do: "the Person is no longer on the event's roster"

  defp why_nothing(:no_longer_open),
    do: "the event takes no more interest, as it took place, is settling up or done"
end
