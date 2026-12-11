defmodule Server.EventPlanning.Application.DraftEvent do
  @moduledoc """
  Drafts an event: a draft, private to its organizers until it is
  published, whose first organizer is the acting Person, in the Discord
  server whose forum it will be posted in. It records `EventDrafted` in
  the same transaction.

  The request states the event's mode: a fixed date, which needs a
  schedule and publishing makes Scheduled, or a call for interest, to see
  who would come before the date is fixed, which publishing makes gauge
  interest, with a tentative schedule or none. A request that states no
  mode, as a client older than the mode sends it, is in the mode its
  schedule states: a fixed date with one, a call for interest without.
  For a schedule, fixed or tentative, the organizer states the start on
  the wall clock of an IANA time zone; the event keeps it as a UTC
  instant, converted with the zone's rules (see
  `Server.EventPlanning.Domain.Schedule`), and the same rules apply to a
  tentative start as to a fixed one.

  An event is posted in its Discord server's forum channel, so none is
  drafted in a Discord server with no forum channel yet
  (`:no_forum_channel`), read through the
  `Server.EventPlanning.Domain.ForumChannels` port it is handed: a
  Discord server admin must run /setup there first. It is checked once the
  Discord server ID is valid, before the other fields, since nothing else
  in the request could make a draft there publishable, and not on a retry
  of a request that drafted its event.

  A request drafted again from a draft names it (`drafted_again_from`):
  the new draft is drafted with the place that draft holds when the
  request is drafted, since the form the organizer typed in cannot carry
  it (see `Server.EventPlanning.Domain.Event.draft/8`); a new event has
  none. Only an event the acting Person organizes is drafted again from:
  any other ID, one that is no EventId included, is refused as invalid
  with one message, so the answer reveals nothing of an event they may
  not see. Its status is not checked: a draft published or cancelled since
  the form opened still holds what its organizer typed. Nor is its
  Discord server: a source in another Discord server than the request's
  is drafted again from too, since the acting Person organizes it and
  sees its place already, so copying it reveals nothing. The source is checked
  last, once the forum channel and every field hold. A retry
  answers the event its first request drafted, with the place copied
  then; the source is part of what a key names, so the key reused with
  another source, or with none, is refused as any other change is.

  Whether the acting Person exists is not checked here, and this context
  does not ask the Identity and Access context: the web layer does, before
  it calls this use case.
  """

  alias Server.EventPlanning.Domain.Description
  alias Server.EventPlanning.Domain.DiscordServerId
  alias Server.EventPlanning.Domain.DraftRequest
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventDuration
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.IdempotencyKey
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.Schedule
  alias Server.EventPlanning.Domain.TimeZone
  alias Server.EventPlanning.Domain.Title

  @typedoc """
  The schedule as the organizer states it: the start on the wall clock of
  the zone, `YYYY-MM-DDTHH:MM`, the zone's IANA name and the duration in
  minutes.
  """
  @type schedule :: %{
          starts_at_local: String.t(),
          time_zone: String.t(),
          duration_minutes: integer()
        }

  @typedoc """
  The draft request: its mode, `fixed_date` or `call_for_interest`, or
  nil when the client states none, as a client older than the mode does,
  and its schedule, nil for a call for interest with no date yet. With no
  mode, the schedule states it, as it did before the mode: a schedule is
  a fixed date, none a call for interest. A request drafted again from a
  draft names that draft by its EventId (`drafted_again_from`); a new
  event names none, the key left out or nil.
  """
  @type input :: %{
          optional(:drafted_again_from) => String.t() | nil,
          required(:acting_person_id) => String.t(),
          required(:idempotency_key) => String.t(),
          required(:discord_server_id) => String.t(),
          required(:title) => String.t(),
          required(:description) => String.t(),
          required(:mode) => String.t() | nil,
          required(:schedule) => schedule() | nil
        }

  @typedoc """
  Which field of the input broke a rule, as the path of keys to it (the
  Discord server under `:server`, as the request nests it), and the rule.
  """
  @type error :: {:invalid, field_path :: [atom(), ...], message :: String.t()}

  @typedoc """
  Whether the request drafted its event (`:drafted`) or retried one that
  did, answered with the event it drafted (`:replayed`): only a draft
  changes anything.
  """
  @type outcome :: :drafted | :replayed

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`, and `forum_channels`, one
  of `Server.EventPlanning.Domain.ForumChannels`, at `now`, the current
  instant, which a start may not be before.
  """
  @spec run(module(), module(), input(), DateTime.t()) ::
          {:ok, Event.t(), outcome()} | {:error, error() | :no_forum_channel}
  def run(events, forum_channels, input, now) do
    input = %{input | mode: stated_mode(input)}

    with {:ok, acting_person_id} <-
           valid([:acting_person_id], PersonId.new(input.acting_person_id)),
         {:ok, idempotency_key} <-
           valid([:idempotency_key], IdempotencyKey.new(input.idempotency_key)) do
      case events.find_draft_request(acting_person_id, idempotency_key) do
        {:ok, drafted} ->
          replay(events, drafted, input)

        {:error, :not_found} ->
          draft(events, forum_channels, input, acting_person_id, idempotency_key, now)
      end
    end
  end

  # The mode a request with none means, as a client older than the mode
  # sends it: a schedule is a fixed date, none a call for interest. The
  # rest of the use case, the key's comparison included, sees that mode, so
  # a request with no mode and one stating it are one request.
  defp stated_mode(%{mode: nil, schedule: nil}), do: "call_for_interest"
  defp stated_mode(%{mode: nil}), do: "fixed_date"
  defp stated_mode(%{mode: mode}), do: mode

  defp draft(events, forum_channels, input, acting_person_id, idempotency_key, now) do
    with {:ok, event} <- event(events, forum_channels, input, acting_person_id, now) do
      add(events, input, event, acting_person_id, idempotency_key)
    end
  end

  # A retry: the event its first request drafted, as it is now. The rules
  # are not checked again, since the request passed them when it drafted
  # it, and a retry after the start passed still gets its event. Another
  # request under the same key is refused: a key names one draft.
  defp replay(events, %DraftRequest{event_id: event_id} = drafted, input) do
    if DraftRequest.same_request?(drafted, asked(drafted, input)) do
      {:ok, event} = events.fetch(event_id)
      {:ok, event, :replayed}
    else
      {:error,
       {:invalid, [:idempotency_key],
        "this idempotency key was used for another draft: send a new key for a new draft"}}
    end
  end

  # The request as a DraftRequest under the same key, to compare with the
  # one that drafted: its start as the instant the zone's rules give it,
  # or nil when they give none, which no stored request with a zone has.
  # The mode is compared as asked, so the same date as a fixed date and as
  # a call for interest are two drafts, and so is the draft drafted again
  # from: one drafted again from a draft, one from another and a new event
  # are three. A call for interest with no date states no schedule, a
  # value like any other: only another such call for interest compares
  # equal to it.
  defp asked(%DraftRequest{} = drafted, input) do
    struct!(
      %DraftRequest{
        drafted
        | discord_server_id: input.discord_server_id,
          title: input.title,
          description: input.description,
          mode: input.mode,
          drafted_again_from: Map.get(input, :drafted_again_from)
      },
      asked_schedule(input.schedule)
    )
  end

  defp asked_schedule(nil), do: [starts_at: nil, time_zone: nil, duration_minutes: nil]

  defp asked_schedule(schedule) do
    [
      starts_at: instant(schedule),
      time_zone: schedule.time_zone,
      duration_minutes: schedule.duration_minutes
    ]
  end

  defp instant(schedule) do
    with {:ok, local} <- starts_at_local(schedule.starts_at_local),
         {:ok, time_zone} <- TimeZone.new(schedule.time_zone),
         {:ok, instant} <- Schedule.instant(local, time_zone) do
      instant
    else
      {:error, _reason} -> nil
    end
  end

  # The event the request describes, checked field by field, in the order
  # of the request, stopping at the first that breaks a rule. The Discord
  # server's forum channel is checked as soon as the Discord server is
  # known: without one, nothing else in the request could make a draft
  # there publishable. The draft it is drafted again from, if any, comes
  # last, for the place it holds.
  defp event(events, forum_channels, input, acting_person_id, now) do
    with {:ok, discord_server_id} <-
           valid([:server, :discord_server_id], DiscordServerId.new(input.discord_server_id)),
         :ok <- has_forum_channel(forum_channels, discord_server_id),
         {:ok, title} <- valid([:title], Title.new(input.title)),
         {:ok, description} <- valid([:description], Description.new(input.description)),
         {:ok, mode} <- mode(input.mode),
         {:ok, schedule} <- schedule(mode, input.schedule, now),
         {:ok, place} <- place(events, Map.get(input, :drafted_again_from), acting_person_id) do
      {event, event_drafted} =
        Event.draft(
          events.next_id(),
          discord_server_id,
          acting_person_id,
          title,
          description,
          mode,
          schedule,
          place
        )

      {:ok, {event, event_drafted}}
    end
  end

  # A new event has no place; one drafted again from a draft gets the
  # place that draft holds now.
  defp place(_events, nil, _acting_person_id), do: {:ok, nil}

  defp place(events, drafted_again_from, acting_person_id) do
    with {:ok, source_id} <- source_id(drafted_again_from),
         {:ok, source} <- source(events, source_id, acting_person_id) do
      {:ok, source.place}
    end
  end

  # No event has an ID that is no EventId.
  defp source_id(drafted_again_from) do
    case EventId.new(drafted_again_from) do
      {:ok, source_id} -> {:ok, source_id}
      {:error, {:invalid, _message}} -> {:error, not_a_source()}
    end
  end

  # Only an organizer of the source drafts again from it. Anyone else
  # gets what a missing event gets, so the answer reveals nothing of an
  # event they may not see.
  defp source(events, source_id, acting_person_id) do
    with {:ok, source} <- events.fetch(source_id),
         true <- Event.organizer?(source, acting_person_id) do
      {:ok, source}
    else
      _not_a_source -> {:error, not_a_source()}
    end
  end

  defp not_a_source,
    do:
      {:invalid, [:drafted_again_from],
       "no event you organize has this ID: draft again from one of your own"}

  # An event is posted in its Discord server's forum channel, which a
  # Discord server admin sets with /setup: until then, nothing is drafted
  # there.
  defp has_forum_channel(forum_channels, %DiscordServerId{value: discord_server_id}) do
    case forum_channels.forum_channel(discord_server_id) do
      {:ok, _forum_channel_id} -> :ok
      :none -> {:error, :no_forum_channel}
    end
  end

  defp mode("fixed_date"), do: {:ok, :fixed_date}
  defp mode("call_for_interest"), do: {:ok, :call_for_interest}

  defp mode(_other),
    do: {:error, {:invalid, [:mode], "the mode is fixed_date or call_for_interest"}}

  # A fixed date is its schedule; a call for interest with no date yet
  # states none, and has none.
  defp schedule(:fixed_date, nil, _now),
    do: {:error, {:invalid, [:schedule], "a fixed date needs a schedule"}}

  defp schedule(:call_for_interest, nil, _now), do: {:ok, nil}

  defp schedule(_mode, schedule, now) do
    with {:ok, starts_at_local} <- starts_at_local(schedule.starts_at_local),
         {:ok, time_zone} <- valid([:schedule, :time_zone], TimeZone.new(schedule.time_zone)),
         {:ok, duration} <-
           valid([:schedule, :duration_minutes], EventDuration.new(schedule.duration_minutes)) do
      valid(
        [:schedule, :starts_at_local],
        Schedule.from_local(starts_at_local, time_zone, duration, now)
      )
    end
  end

  # The spec's pattern lets through a day the calendar does not have, such
  # as February 30.
  defp starts_at_local(starts_at_local) do
    case NaiveDateTime.from_iso8601(starts_at_local <> ":00") do
      {:ok, naive} ->
        {:ok, naive}

      {:error, _reason} ->
        {:error,
         {:invalid, [:schedule, :starts_at_local],
          "the start is a day and time of the calendar, YYYY-MM-DDTHH:MM"}}
    end
  end

  defp valid(_field_path, {:ok, value}), do: {:ok, value}

  defp valid(field_path, {:error, {:invalid, message}}),
    do: {:error, {:invalid, field_path, message}}

  defp add(events, input, {event, event_drafted}, acting_person_id, idempotency_key) do
    request =
      struct!(
        %DraftRequest{
          acting_person_id: acting_person_id,
          idempotency_key: idempotency_key,
          event_id: event.id,
          discord_server_id: input.discord_server_id,
          title: input.title,
          description: input.description,
          mode: input.mode,
          drafted_again_from: Map.get(input, :drafted_again_from),
          starts_at: nil,
          time_zone: nil,
          duration_minutes: nil
        },
        stored_schedule(event.schedule, input.schedule)
      )

    case events.add_draft(event, request, [event_drafted]) do
      :ok ->
        {:ok, event, :drafted}

      # Another request with the key committed after this one looked: it
      # won, and this one answers as its retry. The winner cannot be gone
      # by the time of this read: nothing deletes a draft request.
      {:error, :idempotency_key_taken} ->
        {:ok, drafted} = events.find_draft_request(acting_person_id, idempotency_key)
        replay(events, drafted, input)
    end
  end

  # The schedule as the request asked for it: the start as the instant the
  # event keeps, the zone and duration as sent. A call for interest keeps
  # none.
  defp stored_schedule(nil = _event_schedule, nil = _asked),
    do: [starts_at: nil, time_zone: nil, duration_minutes: nil]

  defp stored_schedule(%Schedule{starts_at: starts_at}, asked),
    do: [
      starts_at: starts_at,
      time_zone: asked.time_zone,
      duration_minutes: asked.duration_minutes
    ]
end
