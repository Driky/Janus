defmodule Bot.Discord.Infrastructure.ConfirmRequests do
  @moduledoc """
  Runs a confirm request for a critical handler of a domain event that
  asks those Interested to confirm (`Bot.Discord.Application.AskToConfirm`,
  run by `Bot.Discord.Infrastructure.EventPosts`), and logs how it ended,
  so every such handler fails, warns and says why it asked nobody in the
  same words. A failure is logged as an error, with why, and returned,
  for the dispatcher to freeze the Event; a claim another run holds is
  returned too, logged as a warning, since the second bot of every
  overlapping deploy meets it. What leaves nobody to ask is no failure,
  logged at info, or as a warning for a post a moderator deleted, and a
  lookup cut at its bound, which may mention some twice, is warned of.
  The lines name the event, the post and the Event version, never a
  member.
  """

  alias Bot.Discord.Application.AskToConfirm
  alias Bot.Discord.Application.StoppedRunMessages
  alias Bot.Discord.Infrastructure.EventPosts

  require Logger

  @doc "Asks for `request`, logging how it ended, and returns its failure, if any."
  @spec ask(AskToConfirm.request()) :: :ok | {:error, AskToConfirm.failure()}
  def ask(request) do
    case EventPosts.ask_to_confirm(request) do
      {:ok, outcome} ->
        log_outcome(request, outcome)

      # Expected of the second bot in every overlapping deploy: the
      # failure freezes the Event, which must stay frozen until the run
      # holding the claim is done or its lease ends, lest this bot move
      # its checkpoint past a request a bot being stopped never finishes.
      {:error, {:claim_request, :held} = failure} = failed ->
        Logger.warning(
          "Asking those Interested in event #{request.event_id} to confirm its date waits: " <>
            "#{EventPosts.describe(failure)}. The event is frozen on purpose until that " <>
            "run completes the request or its lease ends."
        )

        failed

      {:error, failure} = failed ->
        Logger.error(
          "Asking those Interested in event #{request.event_id} to confirm its date failed: " <>
            "#{EventPosts.describe(failure)}. The event is frozen until it succeeds; " <>
            "meanwhile the organizer's Refresh on the setup card draws its post."
        )

        failed
    end
  end

  @doc """
  Draws the post of the event of `request` without asking anyone, since
  `why_not` (`:same_moment`: its reschedule changed the time zone alone,
  at the same moment for as long, so every confirmation still holds),
  logging that it asked nobody, and returns the drawing's failure, if any,
  logged as an error, for the dispatcher to freeze the Event.
  """
  @spec draw_without_asking(AskToConfirm.request(), :same_moment) ::
          :ok | {:error, term()}
  def draw_without_asking(request, why_not) do
    case EventPosts.draw(request.event_id) do
      :ok ->
        log_outcome(request, why_not)

      {:error, failure} = failed ->
        Logger.error(
          "Drawing the post of event #{request.event_id} with its new date failed: " <>
            "#{EventPosts.describe(failure)}. The event is frozen until it succeeds; " <>
            "meanwhile the organizer's Refresh on the setup card draws its post."
        )

        failed
    end
  end

  # A resumed request whose lookup was cut: the run asked everyone it did
  # not find asked, and only the log can say that some may be mentioned
  # twice.
  defp log_outcome(request, {:asked_past_cut, count}) do
    Logger.warning(
      "Asked #{count} Interested in event #{request.event_id} to confirm its date (Event " <>
        "version #{request.event_version}) without telling whom a stopped run of its request " <>
        "asked already: the first #{StoppedRunMessages.most_read()} messages posted in its post since its request was " <>
        "first claimed, #{after_what(request.why)}, hold no end of them, so some may be " <>
        "mentioned twice, rather than the request be lost."
    )
  end

  # Nobody can be asked in a post a moderator deleted, now or on a retry,
  # so the Event is not frozen over it.
  defp log_outcome(request, {:post_gone, post_id}) do
    Logger.warning(
      "Asked nobody in event #{request.event_id} to confirm its date: its forum post " <>
        "#{post_id} is gone from Discord (a moderator deleted it or its status card), and no " <>
        "other post can be recorded for the event."
    )
  end

  defp log_outcome(_request, {:asked, _count}), do: :ok

  # Nothing to ask is no failure: the Event is not frozen over it.
  defp log_outcome(request, nothing_to_ask) do
    Logger.info(
      "Asked nobody in event #{request.event_id} to confirm its date: " <>
        "#{why_nobody(nothing_to_ask)}."
    )
  end

  # What the request asks after, in its kind's words.
  defp after_what(:date_set), do: "after the date was set"
  defp after_what(:rescheduled), do: "after the date changed"

  defp why_nobody(:nobody_to_ask), do: "nobody Interested has a Discord account"
  defp why_nobody(:asked_already), do: "its request asked everyone Interested already"

  defp why_nobody(:same_moment),
    do:
      "its time zone alone changed, at the same moment for as long, so every " <>
        "confirmation still holds"

  defp why_nobody(:superseded),
    do: "a later change set the event's date since, and asks for itself"

  defp why_nobody({:not_scheduled, status}),
    do: "the event is " <> String.replace(status, "_", " ")
end
