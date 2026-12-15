defmodule Bot.Discord.Infrastructure.EventPosts do
  @moduledoc """
  Runs the use cases that write an event's post with the ports configured
  under `:event_post` in `config/config.exs` (the server port, the forums
  and forum posts ports, and the delay before their one retry), for every
  caller. `draw/1` runs `Bot.Discord.Application.DrawEventPost`, which
  draws the whole post, for the `EventPublished` handler and a setup
  card's Refresh and Publish, which repair a post the handlers could not
  draw, or a recorded one left wrong. `update_status_card/2` runs
  `Bot.Discord.Application.UpdateStatusCard`, which only edits the status
  card, from the event as the server gives it then, for the status card
  edits (`Bot.Discord.Infrastructure.StatusCardEdits`) after a change to
  the event's counts, tally or place; it runs the use case with tallied ports
  instead, which count its Discord requests and note its event's Discord
  server (see `Bot.Discord.Infrastructure.RedrawTally`), and reports
  both. `follow/2` runs `Bot.Discord.Application.FollowEventPost`, which
  makes a Person who declared interest follow the post, drawing it first
  when none is recorded, for the `InterestDeclared` handler, which logs
  how it went. `notify_withdrawal/3` runs
  `Bot.Discord.Application.NotifyWithdrawal`, which tells the organizers
  in the post that a participant withdrew, drawing it first when none is
  recorded, for the `ParticipantWithdrew` handler, which logs how it
  went. `notify_poll_closed/1` runs
  `Bot.Discord.Application.NotifyPollClosed`, which draws the post, then
  tells the organizers by direct message that their date poll closed, for
  the `DatePollClosed` handler, which logs how it went. `bump_date_poll/1`
  runs `Bot.Discord.Application.BumpDatePoll`, which draws the post, then
  mentions in it those who have not voted, for the `DatePollBumpDue`
  handler, which logs how it went.

  It logs, once for every caller, what only the log can say: a post
  recorded that a moderator deleted, which the bot leaves be;
  duplicates of the post Discord refused to delete; and a sweep for
  duplicates that stopped, out of time or refused by Discord; and, for a
  withdrawal notice, a duplicate notice Discord refused to delete or left
  for want of time, which stays until a moderator deletes it, or its
  sweep stopped, after which duplicates may remain (at info when the run
  found the notice posted already, and so posted none). Once the
  post is recorded, the organizer's Refresh of the event's setup card
  (or Publish clicked again) sweeps the
  forum again and tries those duplicates again; a refusal for a lasting
  reason, such as a missing permission, which `/setup` run again gives
  back, repeats until then. A duplicate left by either stays until a
  sweep deletes it, or a moderator does.
  """

  alias Bot.Discord.Application.AskToConfirm
  alias Bot.Discord.Application.BumpDatePoll
  alias Bot.Discord.Application.DrawEventPost
  alias Bot.Discord.Application.FollowEventPost
  alias Bot.Discord.Application.NotifyPollClosed
  alias Bot.Discord.Application.NotifyWithdrawal
  alias Bot.Discord.Application.UpdateStatusCard
  alias Bot.Discord.Infrastructure.RedrawTally
  alias Bot.Discord.Infrastructure.TalliedForumPosts
  alias Bot.Discord.Infrastructure.TalliedForums
  alias Bot.Discord.Infrastructure.TalliedServer

  require Logger

  @doc """
  Draws the post of the event `event_id`: `:ok` once it is drawn, or when
  there is nothing to draw (the event is not published, or its post is
  gone, which this logs), or why the run failed.
  """
  @spec draw(String.t()) :: :ok | {:error, DrawEventPost.failure()}
  def draw(event_id), do: logged(DrawEventPost.run(ports(), event_id), event_id)

  @doc """
  Updates the status card of the post of the event `event_id` after a
  change to its counts, tally or place: `:ok` once it is updated, or when
  there is nothing to update (the event is not published, or its post is
  gone, which this logs), or why the update failed, with what the update
  spent and learnt (see `Bot.Discord.Infrastructure.RedrawTally`): the
  Discord requests it made, through the forums and forum posts ports it runs
  with, which count them, and the Discord server of the event it read,
  through the server port it runs with, which notes it. An event with no post
  recorded has its whole post drawn, as `draw/1` does, when `missing_post` is
  `:draw`, and is left to publishing's handler, which draws it, when it is
  `:leave` (see `Bot.Discord.Application.UpdateStatusCard`).
  """
  @spec update_status_card(String.t(), UpdateStatusCard.missing_post()) ::
          {:ok | {:error, DrawEventPost.failure()}, RedrawTally.t()}
  def update_status_card(event_id, missing_post) do
    ports = %{
      ports()
      | server: TalliedServer,
        forums: TalliedForums,
        posts: TalliedForumPosts
    }

    RedrawTally.measure(fn ->
      logged(UpdateStatusCard.run(ports, event_id, missing_post), event_id)
    end)
  end

  @doc """
  Makes the Person `person_id` follow the post of the event `event_id`
  (see `Bot.Discord.Application.FollowEventPost`), with the ports a
  drawing of the post runs with, since it may draw the post first, and
  logs how each such drawing ended, as `draw/1` does.
  """
  @spec follow(String.t(), String.t()) ::
          {:ok, FollowEventPost.outcome()} | {:error, FollowEventPost.failure()}
  def follow(event_id, person_id) do
    ports = Map.put(ports(), :drawn, &log_outcome(event_id, &1))
    FollowEventPost.run(ports, event_id, person_id)
  end

  @doc """
  Asks everyone Interested in the event of `request` to confirm, its date
  set (see `Bot.Discord.Application.AskToConfirm`), with the ports a
  drawing of the post runs with, since it draws the post first, and logs
  how each such drawing ended, as `draw/1` does.
  """
  @spec ask_to_confirm(AskToConfirm.request()) ::
          {:ok, AskToConfirm.outcome()} | {:error, AskToConfirm.failure()}
  def ask_to_confirm(request),
    do: AskToConfirm.run(mentioning_ports(request.event_id, "confirm request"), request)

  @doc """
  Bumps the date poll of `request`, mentioning in the event's post those on
  the roster who have not voted (see `Bot.Discord.Application.BumpDatePoll`),
  with the ports a drawing of the post runs with, since it draws the post
  first, and logs how each such drawing ended, as `draw/1` does.
  """
  @spec bump_date_poll(BumpDatePoll.request()) ::
          {:ok, BumpDatePoll.outcome()} | {:error, BumpDatePoll.failure()}
  def bump_date_poll(request),
    do: BumpDatePoll.run(mentioning_ports(request.event_id, "bump"), request)

  # The ports of a run that posts `reply`, which mentions people, in the
  # post of the event `event_id`, as a one-time effect.
  defp mentioning_ports(event_id, reply) do
    Map.put(
      claiming_ports(event_id),
      :not_read_again,
      &log_not_read_again(event_id, reply, &1)
    )
  end

  defp log_not_read_again(event_id, reply, failure) do
    Logger.warning(
      "Posted the #{reply} of event #{event_id}, but could not read the event again " <>
        "afterwards (#{describe(failure)}), so the bot did not check whether it was cancelled " <>
        "or done meanwhile: if it was, and posting the #{reply} reopened its post, the post " <>
        "may stay open until a later drawing of it closes it."
    )
  end

  @doc """
  Tells the organizers of the event of `request`, by direct message, that
  its date poll closed at its deadline (see
  `Bot.Discord.Application.NotifyPollClosed`), with the ports a drawing of
  the post runs with, since it draws the post first, and logs how that
  drawing ended, as `draw/1` does.
  """
  @spec notify_poll_closed(NotifyPollClosed.request()) ::
          {:ok, NotifyPollClosed.outcome()} | {:error, NotifyPollClosed.failure()}
  def notify_poll_closed(request) do
    direct_messages =
      Keyword.fetch!(Application.fetch_env!(:bot, :event_post), :direct_messages)

    request.event_id
    |> claiming_ports()
    |> Map.put(:direct_messages, direct_messages)
    |> NotifyPollClosed.run(request)
  end

  # The ports of a run that draws the post of the event `event_id`, then
  # claims a one-time effect of its domain event.
  defp claiming_ports(event_id) do
    Map.merge(ports(), %{
      drawn: &log_outcome(event_id, &1),
      claimant: claimant(),
      claim_lease:
        Keyword.fetch!(Application.fetch_env!(:bot, :event_post), :one_time_effect_lease)
    })
  end

  # The name a run gives itself in its claims: random, so two runs, of one
  # bot or of two, never share one.
  defp claimant, do: 16 |> :crypto.strong_rand_bytes() |> Base.encode16(case: :lower)

  @doc """
  Tells the organizers of the event `event_id` that the Person
  `person_id` withdrew, for the domain event `envelope_id` (see
  `Bot.Discord.Application.NotifyWithdrawal`), with the ports a drawing of
  the post runs with and the post's messages, since it may draw the post
  first, and logs how each such drawing ended, as `draw/1` does.
  """
  @spec notify_withdrawal(String.t(), String.t(), String.t()) ::
          {:ok, NotifyWithdrawal.outcome()} | {:error, NotifyWithdrawal.failure()}
  def notify_withdrawal(envelope_id, event_id, person_id) do
    messages = Keyword.fetch!(Application.fetch_env!(:bot, :event_post), :post_messages)

    ports =
      ports()
      |> Map.put(:messages, messages)
      |> Map.put(:handler_timeout, handler_timeout())
      |> Map.put(:drawn, &log_outcome(event_id, &1))
      |> Map.put(:swept, &log_sweep(event_id, &1))

    NotifyWithdrawal.run(ports, envelope_id, event_id, person_id)
  end

  # The notice is posted whatever its sweep met: what the sweep left is
  # warned of, naming the post and each message.
  defp log_sweep(_event_id, :swept), do: :ok

  defp log_sweep(event_id, {:duplicates_left, post_id, left}) do
    for {message_id, reason} <- left do
      Logger.warning(
        "The forum post #{post_id} of event #{event_id} keeps a duplicate withdrawal notice, " <>
          "message #{message_id}, #{describe_left_notice(reason)}. The notice is posted; " <>
          "the duplicate stays until a moderator deletes it."
      )
    end
  end

  defp log_sweep(event_id, {:sweep_stopped, post_id, :posted, failure}) do
    Logger.warning(
      "The sweep for duplicate withdrawal notices in the forum post #{post_id} of event " <>
        "#{event_id} stopped: #{describe_stopped_notice_sweep(failure)}. The notice is " <>
        "posted; duplicates may remain until a moderator deletes them."
    )
  end

  # A run that found its notice posted already posted nothing that could
  # be a duplicate: its stopped sweep is no sign of one.
  defp log_sweep(event_id, {:sweep_stopped, post_id, :already_posted, failure}) do
    Logger.info(
      "The sweep for duplicate withdrawal notices in the forum post #{post_id} of event " <>
        "#{event_id} stopped: #{describe_stopped_notice_sweep(failure)}. The notice was " <>
        "posted already and this run posted none; duplicates of other runs may remain until " <>
        "a moderator deletes them."
    )
  end

  defp logged({:ok, outcome}, event_id) do
    log_outcome(event_id, outcome)
    :ok
  end

  defp logged({:error, _failure} = failed, _event_id), do: failed

  defp log_outcome(event_id, {:post_gone, post_id}) do
    Logger.warning(
      "The forum post #{post_id} of event #{event_id} is gone from Discord (a moderator " <>
        "deleted it or its status card), so the bot leaves it be: the server keeps the " <>
        "first post recorded, and replacing a deleted event post is not built yet."
    )
  end

  defp log_outcome(event_id, {:duplicates_left, left}) do
    duplicates =
      Enum.map_join(left, ", ", fn {post_id, reason} -> "#{post_id} (#{inspect(reason)})" end)

    Logger.warning(
      "The forum keeps duplicates of the post of event #{event_id} that Discord refused " <>
        "to delete: #{duplicates}. The organizer's Refresh of the event's setup card " <>
        "tries them again; a refusal for a lasting reason, such as " <>
        "a missing permission, which /setup run again gives back, repeats until then. Until " <>
        "a sweep deletes them, or a moderator does, they stay."
    )
  end

  defp log_outcome(event_id, {:sweep_stopped, failure}) do
    why = describe_stopped_sweep(failure)

    Logger.warning(
      "The sweep for duplicates of the post of event #{event_id} stopped: #{why}. " <>
        "The organizer's Refresh of the event's setup card " <>
        "sweeps again; a refusal for a lasting reason, such as a missing permission, which " <>
        "/setup run again gives back, repeats until then. Until a sweep deletes it, or a " <>
        "moderator does, a duplicate it left stays."
    )
  end

  defp log_outcome(_event_id, _outcome), do: :ok

  @doc """
  What the log says of the event `event_id`, with no post and the status
  `status`, never tagged (`Bot.Discord.Domain.ForumLock.never_tagged?/1`):
  no draw can create its post while it has that status, so it gets none
  until it is done, when its archiving draws the post closed and locked.
  The handlers and Refresh say it alike.
  """
  @spec no_post_ever(String.t(), String.t()) :: String.t()
  def no_post_ever(event_id, status),
    do:
      "The event #{event_id} has no forum post, and its status, #{status}, has no tag to " <>
        "create one with, so it gets no post until it is done, when its archiving draws " <>
        "the post closed and locked."

  @doc "Why a run failed, in words for the log, saying what fixes it where something does."
  @spec describe(
          DrawEventPost.failure()
          | FollowEventPost.failure()
          | AskToConfirm.failure()
          | BumpDatePoll.failure()
          | NotifyPollClosed.notice_failure()
          | NotifyWithdrawal.failure()
        ) :: String.t()
  def describe({:tag_missing, name}),
    do:
      "the forum has no #{name} tag (someone renamed or deleted it): " <>
        "run /setup again, which puts the tags back"

  def describe(:out_of_time),
    do:
      "too little time was left before the handler timeout to start, to go on looking for " <>
        "the post and create it, or to draw again an event that moved on meanwhile; the next " <>
        "run for the event, or a Refresh of its setup card, draws it"

  def describe({:no_time_to_retry, failure}),
    do:
      "#{describe(failure)}, and too little time was left before the handler timeout to try again"

  def describe({:no_status_tag, status}),
    do: "the event has no post yet and its status, #{status}, has no tag to create one with"

  def describe(:no_time_to_follow),
    do:
      "too little time was left before the handler timeout to start making the Person follow " <>
        "the post; the retry of the frozen event follows again"

  def describe(:no_post_recorded),
    do:
      "the event has no forum post yet, which the notice links to; the retry of the frozen " <>
        "event tells its organizers once its post is recorded"

  def describe(:post_not_recorded),
    do:
      "the server named no post for the event once its post was drawn and recorded; the " <>
        "retry of the frozen event follows again"

  def describe({:claim_request, :held}),
    do:
      "another run holds the claim of its confirm request and may be posting it now (a " <>
        "second bot of an overlapping deploy, or a run that failed less than its lease ago); " <>
        "the retry of the frozen event asks nobody once that run completed the request, or " <>
        "posts what is missing once its claim lapsed"

  def describe({:claim_notice, :held}),
    do:
      "another run holds the claim of its notice and may be sending it now (a second bot of " <>
        "an overlapping deploy, or a run that failed less than its lease ago); the retry of " <>
        "the frozen event tells nobody once that run completed the notice, or whom it did " <>
        "not once its claim lapsed"

  def describe({:claim_bump, :held}),
    do:
      "another run holds the claim of its bump and may be posting it now (a second bot of " <>
        "an overlapping deploy, or a run that failed less than its lease ago); the retry of " <>
        "the frozen event posts nothing once that run completed the bump, or what is missing " <>
        "once its claim lapsed"

  def describe({step, reason})
      when step in [
             :read_event,
             :read_discord_account,
             :read_person,
             :read_participation,
             :read_roster,
             :record_post,
             :claim_request,
             :complete_request,
             :claim_notice,
             :complete_notice,
             :claim_bump,
             :complete_bump
           ],
      do: "the server failed at #{step}: #{inspect(reason)}"

  # Not always Discord's refusal: the bot may not know its own user yet,
  # or Discord may be out of reach.
  def describe({:read_messages, reason}),
    do: "reading the channel's messages failed: #{inspect(reason)}"

  # Never Discord refusing the message for an organizer, which does not
  # fail a run.
  def describe({step, reason}) when step in [:open_channel, :send_notice],
    do: "the direct message failed at #{step}: #{inspect(reason)}"

  def describe({step, reason}), do: "Discord refused at #{step}: #{inspect(reason)}"

  @doc """
  Why a follow failed, in words for the log, as `describe/1` says it but
  for a drawing inside the follow that ran out of time: the retry of the
  frozen event draws the post and follows again, not a Refresh, which
  does not unfreeze it.
  """
  @spec describe_follow(FollowEventPost.failure()) :: String.t()
  def describe_follow(:out_of_time),
    do:
      "too little time was left before the handler timeout to draw the post; the retry of " <>
        "the frozen event draws it and follows again"

  def describe_follow({:no_time_to_retry, failure}),
    do:
      "#{describe_follow(failure)}, and too little time was left before the handler timeout " <>
        "to try again"

  def describe_follow(failure), do: describe(failure)

  @doc """
  Why a withdrawal notice failed, in words for the log, as `describe/1`
  says it, but for time running out, which the retry of the frozen event
  repairs, not a Refresh, which does not unfreeze it: the search for the
  notice says it ran out of time and how many pages it read.
  """
  @spec describe_notify(NotifyWithdrawal.failure()) :: String.t()
  def describe_notify(:no_time_to_notify),
    do:
      "too little time was left before the handler timeout to start telling the organizers; " <>
        "the retry of the frozen event tells them"

  # A search that read no page did not run out of time for the post's
  # size: the drawing of the post or the reads before it used the time,
  # as on the retry within a run, which starts with little more than an
  # attempt's time.
  def describe_notify({:search_out_of_time, 0}),
    do:
      "too little time was left before the handler timeout to read the first page of the " <>
        "post's messages, the drawing of the post or the reads before it having used the " <>
        "time; the retry of the frozen event searches again"

  # Each run reads pages only while an attempt's time is left, so the
  # search covers about the messages it can page through in that time: a
  # post with more since the withdrawal ends every run so, the event
  # frozen until a Janus admin dismisses the held domain event.
  def describe_notify({:search_out_of_time, pages_read}),
    do:
      "the search for the notice in the post ran out of time after reading #{pages_read} " <>
        "pages of its messages since the withdrawal; the retry of the frozen event searches " <>
        "again, but a post with more messages since the withdrawal than a run can read in " <>
        "time keeps the event frozen until a Janus admin dismisses the held domain event"

  def describe_notify(:out_of_time),
    do:
      "too little time was left before the handler timeout to draw the post; the retry of " <>
        "the frozen event draws it and tells the organizers"

  # The notice is posted: the retry finds it and tells nobody again, and
  # only closes the post, as for any cancelled or done event found open.
  def describe_notify(:no_time_to_close),
    do:
      "the notice is posted, but too little time was left before the handler timeout to " <>
        "close the post of the event, cancelled or done since; the retry of the frozen " <>
        "event finds the notice posted and closes the post"

  def describe_notify({:no_time_to_retry, failure}),
    do:
      "#{describe_notify(failure)}, and too little time was left before the handler timeout " <>
        "to try again"

  def describe_notify(failure), do: describe(failure)

  @doc """
  Why the sweep for duplicates of a withdrawal notice left one, in words
  for the log, as a clause on the message: Discord refused to delete it,
  or the run had too little time left to try.
  """
  @spec describe_left_notice(term()) :: String.t()
  def describe_left_notice(:no_time_to_delete),
    do: "that the sweep had too little time left before the handler timeout to delete"

  def describe_left_notice(refusal), do: "that Discord refused to delete: #{inspect(refusal)}"

  @doc """
  Why a sweep for duplicates of a withdrawal notice stopped, in words for
  the log: the notice is posted by then, so time running out only cut the
  sweep short, after the pages it read.
  """
  @spec describe_stopped_notice_sweep(
          {:read_messages, term()}
          | {:search_out_of_time, non_neg_integer()}
        ) :: String.t()
  def describe_stopped_notice_sweep({:search_out_of_time, pages_read}),
    do:
      "too little time was left before the handler timeout to read the next page of the " <>
        "post's messages, after reading #{pages_read}"

  def describe_stopped_notice_sweep(failure), do: describe(failure)

  @doc """
  Why a sweep for duplicates stopped, in words for the log: the post is
  drawn by then, so time running out only cut the sweep short.
  """
  @spec describe_stopped_sweep(DrawEventPost.failure()) :: String.t()
  def describe_stopped_sweep(:out_of_time),
    do: "too little time was left before the handler timeout to finish it"

  def describe_stopped_sweep(failure), do: describe(failure)

  # The run's deadline is the stream's handler timeout from now: a run for
  # a domain event handler is killed then, and a setup card's repair
  # gets no more time, so a Refresh never waits on it longer either.
  defp ports do
    config = Application.fetch_env!(:bot, :event_post)

    %{
      server: Application.fetch_env!(:bot, :server),
      forums: Keyword.fetch!(config, :forums),
      posts: Keyword.fetch!(config, :forum_posts),
      retry_delay: Keyword.fetch!(config, :retry_delay),
      deadline: System.monotonic_time(:millisecond) + handler_timeout(),
      attempt_time: Keyword.fetch!(config, :attempt_time)
    }
  end

  defp handler_timeout,
    do: Keyword.fetch!(Application.fetch_env!(:bot, :domain_event_stream), :handler_timeout)
end
