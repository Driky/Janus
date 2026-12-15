defmodule Bot.Discord.Infrastructure.ServerClient do
  @moduledoc """
  The server port (`Bot.Discord.Application.Server`) over HTTP, through the
  generated client in `packages/client_ex`, at the base URL in the `:bot`
  application's `:server_base_url` (from `SERVER_BASE_URL`, see
  `config/runtime.exs`), with the API token in its `:server_api_token` (from
  `SERVER_API_TOKEN`).

  It also implements `Bot.Discord.Infrastructure.StreamCheckpoints`, the
  domain event stream's checkpoint, which the server keeps per consumer,
  `Bot.Discord.Infrastructure.ParkedStreamMessages`, its crash reports and
  replay outcomes, and `Bot.Discord.Infrastructure.FrozenEvents`, the
  freezing of an Event and the holding back of its stream messages: those
  calls take the stream's own base URL and API token.

  A failed call (a ping, resolving a member's Person, saving a Discord
  server's forum channel, asking for a frozen Event's retry now, or
  loading, saving or clearing the stream's checkpoint) is logged here
  once, with its cause, as a warning, and only its reason goes back to
  the caller. A save of the checkpoint the server refused (a `4xx` other
  than `408` and `429`, see
  `Bot.Discord.Infrastructure.StreamCheckpoints.refused?/1`) is an error
  instead: the stream does not try that position again, so the
  checkpoint stays behind until a later save, of a newer position,
  succeeds. Members never see why a call failed. The line names the
  Discord user ID of a member whose Person could not be resolved, never
  their display name. A body in the log line is cut short: its first
  500 characters, or the first 50 entries of a decoded one.
  """

  @behaviour Bot.Discord.Application.Server
  @behaviour Bot.Discord.Infrastructure.StreamCheckpoints
  @behaviour Bot.Discord.Infrastructure.ParkedStreamMessages
  @behaviour Bot.Discord.Infrastructure.FrozenEvents

  require Logger

  alias Bot.Discord.Application.Server
  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.DiscordMember
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.ForumSetup
  alias Bot.Discord.Domain.PersonalEventView
  alias Bot.Discord.Infrastructure.DiscordAccountOnly
  alias Bot.Discord.Infrastructure.StreamCheckpoints
  alias Janus.Client.CancelEventConflict
  alias Janus.Client.CancelEventRequest
  alias Janus.Client.ClaimOneTimeEffectRequest
  alias Janus.Client.ClaimOneTimeEffectResponse
  alias Janus.Client.CloseDatePollConflict
  alias Janus.Client.CloseDatePollRequest
  alias Janus.Client.CompleteOneTimeEffectRequest
  alias Janus.Client.ConfirmAttendanceConflict
  alias Janus.Client.ConfirmAttendanceRequest
  alias Janus.Client.ConsumerPositionResponse
  alias Janus.Client.DatePollBallotAnswer
  alias Janus.Client.DatePollNotFound
  alias Janus.Client.DeclareInterestConflict
  alias Janus.Client.DeclareInterestRequest
  alias Janus.Client.DeclineParticipationConflict
  alias Janus.Client.DeclineParticipationRequest
  alias Janus.Client.DiscordPersonResponse
  alias Janus.Client.DiscordServerContext
  alias Janus.Client.DraftAgainDefaults
  alias Janus.Client.DraftAgainDefaultsConflict
  alias Janus.Client.DraftEventConflict
  alias Janus.Client.DraftEventRequest
  alias Janus.Client.DraftEventSchedule
  alias Janus.Client.Error
  alias Janus.Client.EventForumPost
  alias Janus.Client.EventListEntry
  alias Janus.Client.EventOrganizer
  alias Janus.Client.EventSchedule
  alias Janus.Client.ForumChannelResponse
  alias Janus.Client.FreezeEventRequest
  alias Janus.Client.FreezeEventResponse
  alias Janus.Client.HoldStreamMessageRequest
  alias Janus.Client.HoldStreamMessageResponse
  alias Janus.Client.NewEventDefaults
  alias Janus.Client.OpenDatePollConflict
  alias Janus.Client.OpenDatePollRequest
  alias Janus.Client.OpenDatePollRequestOptions
  alias Janus.Client.Operations
  alias Janus.Client.PersonDiscordAccount
  alias Janus.Client.PersonDiscordAccountNotFound
  alias Janus.Client.PickDateConflict
  alias Janus.Client.PickDateRequest
  alias Janus.Client.PingResponse
  alias Janus.Client.PublishEventConflict
  alias Janus.Client.PublishEventRequest
  alias Janus.Client.RecordEventForumPostRequest
  alias Janus.Client.ReportParkedStreamMessageReplayRequest
  alias Janus.Client.ReportStreamCrashRequest
  alias Janus.Client.RescheduleEventConflict
  alias Janus.Client.RescheduleEventRequest
  alias Janus.Client.ResolveDiscordPersonRequest
  alias Janus.Client.RosterParticipant
  alias Janus.Client.SaveConsumerPositionRequest
  alias Janus.Client.SetDateConflict
  alias Janus.Client.SetDateRequest
  alias Janus.Client.SetForumChannelRequest
  alias Janus.Client.SetPlaceConflict
  alias Janus.Client.SetPlaceRequest
  alias Janus.Client.StreamCrashResponse
  alias Janus.Client.ValidationErrorResponse
  alias Janus.Client.VoteOnDatePollConflict
  alias Janus.Client.VoteOnDatePollRequest
  alias Janus.Client.WithdrawParticipationConflict
  alias Janus.Client.WithdrawParticipationRequest

  @ping_call %{action: "Ping to the server", response: "PingResponse"}

  # The server answers a ping in milliseconds. The bot defers its reply to
  # Discord first, so this need not fit in Discord's 3 seconds; it matches
  # the web app's.
  @timeout_ms 3_000

  # The longest error a crash report or a failed replay's report may carry,
  # as the server's API states it, and how a longer one ends once cut.
  @max_error_length 8_000
  @cut_mark "[cut]"

  # The reads an interaction's first answer waits for, which must reach
  # Discord within its 3 seconds: what prefills a form (a new event's
  # defaults, what drafting again prefills, the event, its date poll) and
  # the events an autocomplete suggests. The server gets half of them.
  @brief_timeout_ms 1_500

  @impl true
  def ping, do: ping(@timeout_ms)

  @doc """
  Pings the server like `ping/0`, giving up after `timeout_ms` milliseconds.

  `client_options` go to the generated operation with the base URL and the
  timeout, for example `:client`, the transport it calls, which tests
  replace to get an answer a real server cannot give yet.
  """
  @spec ping(pos_integer(), keyword()) :: {:ok, String.t()} | {:error, Error.reason()}
  def ping(timeout_ms, client_options \\ []) do
    options = operation_options(timeout_ms, client_options)

    case Operations.ping(options) do
      {:ok, %PingResponse{message: message}} ->
        {:ok, message}

      {:error, %Error{reason: reason} = error} ->
        Logger.warning(failure_line(@ping_call, options[:base_url], error, timeout_ms))
        {:error, reason}
    end
  end

  @impl true
  def resolve_person(member), do: resolve_person(member, @timeout_ms)

  @doc """
  Resolves the Person behind `member` like `resolve_person/1`, giving up
  after `timeout_ms` milliseconds, with `client_options` as for `ping/2`.
  """
  @spec resolve_person(DiscordMember.t(), pos_integer(), keyword()) ::
          {:ok, Server.resolved_person()} | {:error, Error.reason()}
  def resolve_person(%DiscordMember{} = member, timeout_ms, client_options \\ []) do
    options = operation_options(timeout_ms, client_options)

    request = %ResolveDiscordPersonRequest{
      discord_user_id: member.user_id,
      display_name: member.display_name,
      server: server_context(member)
    }

    case Operations.resolve_discord_person(request, options) do
      {:ok, %DiscordPersonResponse{person_id: person_id, created: created?, roles: roles}} ->
        {:ok, %{person_id: person_id, created?: created?, roles: known_roles(roles)}}

      {:error, %Error{reason: reason} = error} ->
        call = %{
          action: "Resolving the Person of Discord user #{member.user_id}",
          response: "DiscordPersonResponse"
        }

        Logger.warning(failure_line(call, options[:base_url], error, timeout_ms))
        {:error, reason}
    end
  end

  @impl true
  def set_forum_channel(member, forum_id),
    do: set_forum_channel(member, forum_id, @timeout_ms)

  @doc """
  Saves the forum channel of the Discord server `member` acts in like
  `set_forum_channel/2`, giving up after `timeout_ms` milliseconds, with
  `client_options` as for `ping/2`.
  """
  @spec set_forum_channel(DiscordMember.t(), String.t(), pos_integer(), keyword()) ::
          :ok | {:error, ForumSetup.server_failure()}
  def set_forum_channel(
        %DiscordMember{server_id: guild_id} = member,
        forum_id,
        timeout_ms,
        client_options \\ []
      ) do
    options = operation_options(timeout_ms, client_options)

    request = %SetForumChannelRequest{
      forum_channel_id: forum_id,
      discord_user_id: member.user_id,
      display_name: member.display_name,
      server: server_context(member)
    }

    case Operations.set_forum_channel(guild_id, request, options) do
      {:ok, %ForumChannelResponse{}} ->
        :ok

      {:error, %Error{reason: reason} = error} ->
        call = %{
          action: "Saving forum channel #{forum_id} of Discord server #{guild_id}",
          response: "ForumChannelResponse"
        }

        Logger.warning(failure_line(call, options[:base_url], error, timeout_ms))
        {:error, save_failure(reason)}
    end
  end

  @impl true
  def draft_event(request), do: draft_event(request, @timeout_ms)

  @doc """
  Drafts an event like `draft_event/1`, giving up on an attempt after
  `timeout_ms` milliseconds, with `client_options` as for `ping/2`. An
  attempt that timed out, could not reach the server, or got a 5xx, a 408
  or a 429 is tried once more, with the same idempotency key, so the server
  drafts once even when the first attempt committed; each failed attempt
  is logged.
  """
  @spec draft_event(Server.draft_request(), pos_integer(), keyword()) ::
          {:ok, Event.t()} | {:error, Server.draft_failure()}
  def draft_event(request, timeout_ms, client_options \\ []) do
    attempt = fn -> attempt_draft(request, timeout_ms, client_options) end

    # A first attempt that failed in a way that may pass is run once more;
    # a second such failure says the server is unavailable.
    with {:error, {:retry, _reason}} <- attempt.(),
         {:error, {:retry, _reason}} <- attempt.(),
         do: {:error, :unavailable}
  end

  # A failure that may not have reached the server, or that it may get
  # past next time: a timeout, a refused connection, a 5xx, a 408 (the
  # server gave up waiting for the request) or a 429. An attempt of a call
  # the server answers the same when it gets it twice marks such a failure
  # `{:retry, reason}`, and the call runs it once more, since a first
  # attempt that timed out may have committed after all. It is also the
  # one rule by which a read's failure is `:unavailable` and a save's
  # `:unreachable`, so every call counts the same failures as passing.
  defp may_pass?(reason) when reason in [:unreachable, :timeout], do: true

  defp may_pass?({status_kind, status})
       when status_kind in [:unexpected_status, :error_response] and
              (status >= 500 or status in [408, 429]),
       do: true

  defp may_pass?(_reason), do: false

  # One attempt, logged when it fails. A failure that may pass is worth one
  # more try; the idempotency key makes a first attempt that committed
  # after all draft nothing more.
  defp attempt_draft(request, timeout_ms, client_options) do
    options = operation_options(timeout_ms, client_options)

    body = %DraftEventRequest{
      acting_person_id: request.person_id,
      server: server_context(request.member),
      title: request.draft.title,
      description: request.draft.description,
      mode: Atom.to_string(request.draft.mode),
      schedule: draft_schedule(request.draft.schedule),
      idempotency_key: request.idempotency_key,
      drafted_again_from: request.drafted_again_from
    }

    case Operations.draft_event(body, options) do
      {:ok, event} ->
        {:ok, to_event(event)}

      {:error, %Error{reason: reason, details: details} = error} ->
        call = %{action: "Drafting an event for Person #{request.person_id}", response: "Event"}
        Logger.warning(failure_line(call, options[:base_url], error, timeout_ms))

        {:error,
         if(may_pass?(reason), do: {:retry, reason}, else: draft_failure(reason, details))}
    end
  end

  # A call for interest with no date yet has a null schedule, which the
  # request requires, so it is sent as null.
  defp draft_schedule(nil), do: nil

  defp draft_schedule(schedule) do
    %DraftEventSchedule{
      starts_at_local: schedule.starts_at_local,
      time_zone: schedule.time_zone,
      duration_minutes: schedule.duration_minutes
    }
  end

  # What the member can put right gets its own reason, from the field the
  # server named; the server's words on a refused start say whether it is
  # past or skipped by the zone's clocks, and the reply quotes them.
  defp draft_failure({:error_response, 422}, %ValidationErrorResponse{errors: errors}) do
    case errors.fields do
      [%{pointer: "/title"} | _more] -> :blank_title
      [%{pointer: "/schedule/time_zone"} | _more] -> :unknown_time_zone
      [%{pointer: "/schedule/starts_at_local", message: why} | _more] -> {:refused_start, why}
      _other_fields -> :rejected
    end
  end

  # No Discord server admin ran /setup in the Discord server yet.
  defp draft_failure(
         {:error_response, 409},
         %DraftEventConflict{errors: %{reason: "no_forum_channel"}}
       ),
       do: :no_forum_channel

  defp draft_failure(_reason, _details), do: :rejected

  @impl true
  def get_event(event_id, person_id), do: get_event(event_id, person_id, @timeout_ms)

  @doc """
  Reads an event like `get_event/2`, giving up after `timeout_ms`
  milliseconds, with `client_options` as for `ping/2`.
  """
  @spec get_event(String.t(), String.t() | nil, pos_integer(), keyword()) ::
          {:ok, Event.t()} | {:error, Server.read_failure()}
  def get_event(event_id, person_id, timeout_ms, client_options \\ []) do
    with {:ok, event} <- read_event(event_id, person_id, timeout_ms, client_options),
         do: with_date_poll(event, person_id, timeout_ms, client_options)
  end

  defp read_event(event_id, person_id, timeout_ms, client_options) do
    options = [acting_person_id: person_id] ++ operation_options(timeout_ms, client_options)

    case Operations.get_event(event_id, options) do
      {:ok, event} ->
        {:ok, to_event(event)}

      {:error, %Error{reason: reason} = error} ->
        call = %{action: "Reading event #{event_id} #{reader(person_id)}", response: "Event"}
        Logger.warning(failure_line(call, options[:base_url], error, timeout_ms))
        {:error, read_failure(reason)}
    end
  end

  # An event picking a date has no schedule, and its cards show its
  # current date poll in the date's place: it is read with it, as the
  # same reader, a second call. Every other event carries none. A poll
  # that cannot be read fails the read of the event: a card drawn without
  # it would pass for the event's whole state.
  defp with_date_poll(%Event{status: "picking_a_date"} = event, person_id, timeout_ms, options) do
    case get_date_poll(event.event_id, person_id, timeout_ms, options) do
      {:ok, poll} ->
        {:ok, %{event | date_poll: poll}}

      # Never expected of an event picking a date: the server is wrong.
      {:error, :no_poll} ->
        Logger.warning(
          "Reading the date poll of event #{event.event_id} #{reader(person_id)} at " <>
            "#{Application.get_env(:bot, :server_base_url)} failed: the event picks a date, " <>
            "yet the server says no date poll was ever opened on it."
        )

        {:error, :rejected}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp with_date_poll(%Event{} = event, _person_id, _timeout_ms, _client_options),
    do: {:ok, event}

  @doc """
  Reads the current date poll of the event `event_id` as the Person
  `person_id` may see the event, or as a reader acting for no Person
  (nil), giving up after `timeout_ms` milliseconds, with `client_options`
  as for `ping/2`. Returns the poll, `:no_poll` for an event on which
  none was ever opened, which is no failure and is not logged, or a
  coarse reason, the whole cause logged: an event the reader may not see
  is `:not_found`.
  """
  @spec get_date_poll(String.t(), String.t() | nil, pos_integer(), keyword()) ::
          {:ok, DatePoll.t()} | {:error, :no_poll | Server.read_failure()}
  def get_date_poll(event_id, person_id, timeout_ms, client_options \\ []) do
    options = [acting_person_id: person_id] ++ operation_options(timeout_ms, client_options)

    case Operations.get_date_poll(event_id, options) do
      {:ok, poll} ->
        {:ok, to_date_poll(poll)}

      {:error,
       %Error{
         reason: {:error_response, 404},
         details: %DatePollNotFound{errors: %{reason: "no_poll"}}
       }} ->
        {:error, :no_poll}

      {:error, %Error{reason: reason} = error} ->
        call = %{
          action: "Reading the date poll of event #{event_id} #{reader(person_id)}",
          response: "DatePoll"
        }

        Logger.warning(failure_line(call, options[:base_url], error, timeout_ms))
        {:error, read_failure(reason)}
    end
  end

  defp to_date_poll(%Janus.Client.DatePoll{} = poll) do
    %DatePoll{
      date_poll_id: poll.id,
      status: poll.status,
      deadline_at: poll.deadline_at,
      duration_minutes: poll.duration_minutes,
      time_zone: poll.time_zone,
      bump_every_day: poll.bump_every_day,
      # Absent from the answer of a server older than the setting, which
      # auto-accepts no leader.
      auto_accept: poll.auto_accept == true,
      options:
        for option <- poll.options do
          %{
            option_id: option.id,
            starts_at: option.starts_at,
            yes_count: option.yes_count,
            if_needed_count: option.if_needed_count
          }
        end,
      leader: to_leader(poll.leader),
      own_answers: own_answers(poll.own_ballot),
      voter_ids: Enum.map(poll.ballots, & &1.person_id)
    }
  end

  defp to_leader(%Janus.Client.DatePollClearLeader{option_id: option_id}),
    do: {:clear_leader, option_id}

  defp to_leader(%Janus.Client.DatePollTie{option_ids: option_ids}), do: {:tie, option_ids}
  defp to_leader(%Janus.Client.DatePollNoLeader{}), do: :none

  defp own_answers(nil), do: nil

  defp own_answers(%Janus.Client.DatePollBallot{answers: answers}),
    do: Map.new(answers, &{&1.option_id, to_answer(&1.answer)})

  # The spec's enum, which the generated client checks.
  defp to_answer("yes"), do: :yes
  defp to_answer("if_needed"), do: :if_needed
  defp to_answer("no"), do: :no

  @impl true
  def get_date_poll(event_id, person_id), do: get_date_poll(event_id, person_id, @timeout_ms)

  @impl true
  def vote_on_date_poll(event_id, request),
    do: vote_on_date_poll(event_id, request, @timeout_ms)

  @doc """
  Casts a ballot like `vote_on_date_poll/2`, giving up after `timeout_ms`
  milliseconds, with `client_options` as for `ping/2`. A failure is
  logged. The call is never tried again: one that timed out may have
  committed, and a retry could land after a newer vote of the same
  member and replace it. Such a failure is `:unavailable`, and the
  member's next submission is their latest ballot.
  """
  @spec vote_on_date_poll(String.t(), Server.vote_request(), pos_integer(), keyword()) ::
          {:ok, DatePoll.t()} | {:error, Server.vote_failure()}
  def vote_on_date_poll(event_id, request, timeout_ms, client_options \\ []) do
    options = operation_options(timeout_ms, client_options)

    body = %VoteOnDatePollRequest{
      acting_person_id: request.person_id,
      answers:
        for {option_id, answer} <- request.answers do
          %DatePollBallotAnswer{option_id: option_id, answer: Atom.to_string(answer)}
        end
    }

    case Operations.vote_on_date_poll(event_id, body, options) do
      {:ok, poll} ->
        {:ok, to_date_poll(poll)}

      {:error, %Error{reason: reason, details: details} = error} ->
        call = %{
          action: "Voting on the date poll of event #{event_id} for Person #{request.person_id}",
          response: "DatePoll"
        }

        Logger.warning(failure_line(call, options[:base_url], error, timeout_ms))
        {:error, vote_failure(reason, details)}
    end
  end

  # The 409 says why the vote is not taken, machine readably. A 422 naming
  # an answer, or the answers as a whole, is a ballot that is not the
  # current poll's: the bot sends every date option its dropdown was drawn
  # with, so the poll was replaced since. A 409 or 422 the spec does not
  # describe is refused otherwise.
  @vote_conflicts %{
    "not_published" => :not_published,
    "no_longer_open" => :no_longer_open,
    "no_poll" => :no_poll,
    "poll_closed" => :poll_closed,
    "not_on_roster" => :not_on_roster
  }

  defp vote_failure({:error_response, 409}, %VoteOnDatePollConflict{errors: %{reason: reason}})
       when is_map_key(@vote_conflicts, reason),
       do: Map.fetch!(@vote_conflicts, reason)

  defp vote_failure({:error_response, 422}, %ValidationErrorResponse{errors: errors}) do
    case errors.fields do
      [%{pointer: "/answers" <> _answer} | _more] -> :poll_changed
      _other_fields -> :rejected
    end
  end

  defp vote_failure(reason, _details), do: read_failure(reason)

  @impl true
  def get_event_briefly(event_id), do: read_event(event_id, nil, @brief_timeout_ms, [])

  @impl true
  def get_date_poll_briefly(event_id), do: get_date_poll(event_id, nil, @brief_timeout_ms)

  @impl true
  def open_date_poll(event_id, request), do: open_date_poll(event_id, request, @timeout_ms)

  @doc """
  Opens a date poll on an event like `open_date_poll/2`, giving up after
  `timeout_ms` milliseconds, with `client_options` as for `ping/2`. Its
  auto-accept setting is sent only when it is on: left out, it is off, and
  a server older than the setting refuses a poll that names it.
  """
  @spec open_date_poll(String.t(), Server.open_date_poll_request(), pos_integer(), keyword()) ::
          {:ok, DatePoll.t()} | {:error, Server.open_date_poll_failure()}
  def open_date_poll(event_id, request, timeout_ms, client_options \\ []) do
    options = operation_options(timeout_ms, client_options)
    poll = request.poll

    body = %OpenDatePollRequest{
      acting_person_id: request.person_id,
      options:
        for(start <- poll.options, do: %OpenDatePollRequestOptions{starts_at_local: start}),
      duration_minutes: poll.duration_minutes,
      time_zone: poll.time_zone,
      deadline_at_local: poll.deadline_at_local,
      bump_every_day: poll.bump_every_day,
      auto_accept: if(poll.auto_accept, do: true)
    }

    case Operations.open_date_poll(event_id, body, options) do
      {:ok, opened} ->
        {:ok, to_date_poll(opened)}

      {:error, %Error{reason: reason, details: details} = error} ->
        call = %{
          action: "Opening a date poll on event #{event_id} for Person #{request.person_id}",
          response: "DatePoll"
        }

        Logger.warning(failure_line(call, options[:base_url], error, timeout_ms))
        {:error, open_date_poll_failure(reason, details)}
    end
  end

  # The 403 is the one the spec describes: the Person does not organize
  # the event. The 409 says which conflict it is, machine readably, and
  # the 422 which field it refused, with the server's words where the
  # member can put it right. A 409 without a reason the spec describes is
  # refused otherwise.
  @open_date_poll_conflicts %{
    "not_published" => :not_published,
    "poll_already_open" => :poll_already_open,
    "already_scheduled" => :already_scheduled,
    "already_took_place" => :already_took_place,
    "already_cancelled" => :already_cancelled
  }

  defp open_date_poll_failure({:error_response, 403}, _details), do: :not_an_organizer

  defp open_date_poll_failure({:error_response, 409}, %OpenDatePollConflict{
         errors: %{reason: reason}
       })
       when is_map_key(@open_date_poll_conflicts, reason),
       do: Map.fetch!(@open_date_poll_conflicts, reason)

  defp open_date_poll_failure({:error_response, 422}, %ValidationErrorResponse{errors: errors}) do
    case errors.fields do
      [%{pointer: "/time_zone"} | _more] -> :unknown_time_zone
      [%{pointer: "/duration_minutes"} | _more] -> :refused_duration
      [%{pointer: "/options", message: why} | _more] -> {:refused_options, why}
      [%{pointer: "/deadline_at_local", message: why} | _more] -> {:refused_deadline, why}
      [%{pointer: "/options/" <> rest, message: why} | _more] -> refused_option(rest, why)
      _other_fields -> :rejected
    end
  end

  defp open_date_poll_failure(reason, _details), do: read_failure(reason)

  # The date option a 422 names by its place in the list, from 0.
  defp refused_option(rest, why) do
    with [index, "starts_at_local"] <- String.split(rest, "/"),
         {index, ""} <- Integer.parse(index) do
      {:refused_option, index, why}
    else
      _other_pointer -> :rejected
    end
  end

  @impl true
  def close_date_poll(event_id, date_poll_id, person_id),
    do: close_date_poll(event_id, date_poll_id, person_id, @timeout_ms)

  @doc """
  Closes a date poll like `close_date_poll/3`, giving up after
  `timeout_ms` milliseconds, with `client_options` as for `ping/2`. A
  failure is logged.
  """
  @spec close_date_poll(String.t(), String.t(), String.t(), pos_integer(), keyword()) ::
          {:ok, DatePoll.t()} | {:error, Server.close_date_poll_failure()}
  def close_date_poll(event_id, date_poll_id, person_id, timeout_ms, client_options \\ []) do
    options = operation_options(timeout_ms, client_options)
    body = %CloseDatePollRequest{acting_person_id: person_id, date_poll_id: date_poll_id}

    case Operations.close_date_poll(event_id, body, options) do
      {:ok, poll} ->
        {:ok, to_date_poll(poll)}

      {:error, %Error{reason: reason, details: details} = error} ->
        call = %{
          action:
            "Closing the date poll #{date_poll_id} of event #{event_id} for Person #{person_id}",
          response: "DatePoll"
        }

        Logger.warning(failure_line(call, options[:base_url], error, timeout_ms))
        {:error, close_date_poll_failure(reason, details)}
    end
  end

  # The 403 is the one the spec describes: the Person does not organize
  # the event. The 409 says why there is no poll to close, machine
  # readably; one without a reason the spec describes is refused otherwise.
  defp close_date_poll_failure({:error_response, 403}, _details), do: :not_an_organizer

  defp close_date_poll_failure(
         {:error_response, 409},
         %CloseDatePollConflict{errors: %{reason: "not_published"}}
       ),
       do: :not_published

  defp close_date_poll_failure(
         {:error_response, 409},
         %CloseDatePollConflict{errors: %{reason: "no_poll"}}
       ),
       do: :no_poll

  defp close_date_poll_failure(
         {:error_response, 409},
         %CloseDatePollConflict{errors: %{reason: "poll_changed"}}
       ),
       do: :poll_changed

  defp close_date_poll_failure(reason, _details), do: read_failure(reason)

  @impl true
  def pick_date(event_id, option_id, person_id),
    do: pick_date(event_id, option_id, person_id, @timeout_ms)

  @doc """
  Picks a date option as an event's date like `pick_date/3`, giving up
  after `timeout_ms` milliseconds, with `client_options` as for `ping/2`. A
  failure is logged.
  """
  @spec pick_date(String.t(), String.t(), String.t(), pos_integer(), keyword()) ::
          {:ok, Event.t()} | {:error, Server.pick_date_failure()}
  def pick_date(event_id, option_id, person_id, timeout_ms, client_options \\ []) do
    options = operation_options(timeout_ms, client_options)
    body = %PickDateRequest{acting_person_id: person_id, option_id: option_id}

    case Operations.pick_date(event_id, body, options) do
      {:ok, event} ->
        {:ok, to_event(event)}

      {:error, %Error{reason: reason, details: details} = error} ->
        call = %{
          action: "Picking the date of event #{event_id} for Person #{person_id}",
          response: "Event"
        }

        Logger.warning(failure_line(call, options[:base_url], error, timeout_ms))
        {:error, pick_date_failure(reason, details)}
    end
  end

  # The 403 is the one the spec describes: the Person does not organize the
  # event. The 409 says why no date is picked, machine readably; one without
  # a reason the spec describes is refused otherwise. A 422 naming the date
  # option is one the current poll does not have: the bot sends the ID its
  # dropdown was drawn with, so the poll was replaced since.
  @pick_conflicts %{
    "not_published" => :not_published,
    "no_poll" => :no_poll,
    "already_scheduled" => :already_scheduled,
    "already_took_place" => :already_took_place,
    "already_cancelled" => :already_cancelled,
    "option_passed" => :option_passed
  }

  defp pick_date_failure({:error_response, 403}, _details), do: :not_an_organizer

  defp pick_date_failure({:error_response, 409}, %PickDateConflict{errors: %{reason: reason}})
       when is_map_key(@pick_conflicts, reason),
       do: Map.fetch!(@pick_conflicts, reason)

  defp pick_date_failure({:error_response, 422}, %ValidationErrorResponse{errors: errors}) do
    case errors.fields do
      [%{pointer: "/option_id"} | _more] -> :poll_changed
      _other_fields -> :rejected
    end
  end

  defp pick_date_failure(reason, _details), do: read_failure(reason)

  @impl true
  def get_personal_event_view(event_id, person_id),
    do: get_personal_event_view(event_id, person_id, @timeout_ms)

  @doc """
  Reads a personal event view like `get_personal_event_view/2`, giving up
  after `timeout_ms` milliseconds, with `client_options` as for `ping/2`.
  """
  @spec get_personal_event_view(String.t(), String.t(), pos_integer(), keyword()) ::
          {:ok, PersonalEventView.t()} | {:error, Server.read_failure()}
  def get_personal_event_view(event_id, person_id, timeout_ms, client_options \\ []) do
    options = [acting_person_id: person_id] ++ operation_options(timeout_ms, client_options)

    case Operations.get_personal_event_view(event_id, options) do
      {:ok, view} ->
        with {:ok, event} <-
               with_date_poll(to_event(view.event), person_id, timeout_ms, client_options) do
          {:ok,
           %PersonalEventView{
             person_id: person_id,
             event: event,
             participation_status: view.participation_status,
             roster: Enum.map(view.roster, &to_roster_participant/1)
           }}
        end

      {:error, %Error{reason: reason} = error} ->
        call = %{
          action: "Reading the personal event view of event #{event_id} for Person #{person_id}",
          response: "PersonalEventView"
        }

        Logger.warning(failure_line(call, options[:base_url], error, timeout_ms))
        {:error, read_failure(reason)}
    end
  end

  @impl true
  def get_event_roster(event_id), do: get_event_roster(event_id, @timeout_ms)

  @doc """
  Reads an event's roster like `get_event_roster/1`, giving up after
  `timeout_ms` milliseconds, with `client_options` as for `ping/2`.
  """
  @spec get_event_roster(String.t(), pos_integer(), keyword()) ::
          {:ok, [Bot.Discord.Domain.RosterParticipant.t()]} | {:error, Server.read_failure()}
  def get_event_roster(event_id, timeout_ms, client_options \\ []) do
    options = operation_options(timeout_ms, client_options)

    case Operations.get_event_roster(event_id, options) do
      {:ok, roster} ->
        {:ok, Enum.map(roster.roster, &to_roster_participant/1)}

      {:error, %Error{reason: reason} = error} ->
        call = %{action: "Reading the roster of event #{event_id}", response: "EventRoster"}
        Logger.warning(failure_line(call, options[:base_url], error, timeout_ms))
        {:error, read_failure(reason)}
    end
  end

  @impl true
  def claim_one_time_effect(effect, claimant, lease_ms),
    do: claim_one_time_effect(effect, claimant, lease_ms, @timeout_ms)

  @doc """
  Claims a one-time effect like `claim_one_time_effect/3`, giving up after
  `timeout_ms` milliseconds, with `client_options` as for `ping/2`. It is
  claimed under the consumer the domain event stream reads under, the
  bot's API client name, and its lease is sent in whole seconds, rounded
  up.
  """
  @spec claim_one_time_effect(
          Server.one_time_effect(),
          String.t(),
          pos_integer(),
          pos_integer(),
          keyword()
        ) :: {:ok, Server.claim()} | {:error, :unavailable | :rejected}
  def claim_one_time_effect(effect, claimant, lease_ms, timeout_ms, client_options \\ []) do
    options = operation_options(timeout_ms, client_options)

    request = %ClaimOneTimeEffectRequest{
      effect: effect.effect,
      event_id: effect.event_id,
      event_version: effect.event_version,
      claimant: claimant,
      lease_seconds: div(lease_ms + 999, 1000)
    }

    case Operations.claim_one_time_effect(stream_consumer(), request, options) do
      {:ok, %ClaimOneTimeEffectResponse{claim: "first"}} ->
        {:ok, :first}

      # The server sends when the effect was first claimed with every
      # resumed answer.
      {:ok, %ClaimOneTimeEffectResponse{claim: "resumed", first_claimed_at: %DateTime{} = at}} ->
        {:ok, {:resumed, at}}

      {:ok, %ClaimOneTimeEffectResponse{claim: "held"}} ->
        {:ok, :held}

      {:ok, %ClaimOneTimeEffectResponse{claim: "completed"}} ->
        {:ok, :completed}

      {:error, %Error{} = error} ->
        call = %{
          action: effect_action("Claiming", effect),
          response: "ClaimOneTimeEffectResponse"
        }

        failed_effect_call(call, error, options, timeout_ms)
    end
  end

  @impl true
  def complete_one_time_effect(effect), do: complete_one_time_effect(effect, @timeout_ms)

  @doc """
  Completes a one-time effect like `complete_one_time_effect/1`, giving
  up after `timeout_ms` milliseconds, with `client_options` as for
  `ping/2`, under the consumer it was claimed under.
  """
  @spec complete_one_time_effect(Server.one_time_effect(), pos_integer(), keyword()) ::
          :ok | {:error, :unavailable | :rejected}
  def complete_one_time_effect(effect, timeout_ms, client_options \\ []) do
    options = operation_options(timeout_ms, client_options)

    request = %CompleteOneTimeEffectRequest{
      effect: effect.effect,
      event_id: effect.event_id,
      event_version: effect.event_version
    }

    # The generated spec types a 204 as :ok, while the transport returns
    # {:ok, nil} for its empty body: anything but an error is the 204.
    case Operations.complete_one_time_effect(stream_consumer(), request, options) do
      {:error, %Error{} = error} ->
        call = %{action: effect_action("Completing", effect), response: "empty answer"}
        failed_effect_call(call, error, options, timeout_ms)

      _no_content ->
        :ok
    end
  end

  # A claim or a completion the server did not answer: the line names the
  # effect and its domain event, and the run gets whether a retry may
  # meet it (an older server without the operation, answering 404, is
  # refused for good, as any other refusal).
  defp failed_effect_call(call, error, options, timeout_ms) do
    Logger.warning(failure_line(call, options[:base_url], error, timeout_ms))
    if may_pass?(error.reason), do: {:error, :unavailable}, else: {:error, :rejected}
  end

  defp effect_action(doing, effect),
    do:
      "#{doing} the one-time effect #{effect.effect} of Event #{effect.event_id} at " <>
        "Event version #{effect.event_version}"

  @impl true
  def find_events_by_name(user_id, server_id, name),
    do: find_events_by_name(user_id, server_id, name, @brief_timeout_ms)

  @doc """
  Finds events by name like `find_events_by_name/3`, giving up after
  `timeout_ms` milliseconds, with `client_options` as for `ping/2`.
  """
  @spec find_events_by_name(String.t(), String.t(), String.t(), pos_integer(), keyword()) ::
          {:ok, [Bot.Discord.Domain.EventListEntry.t()]} | {:error, :unavailable | :rejected}
  def find_events_by_name(user_id, server_id, name, timeout_ms, client_options \\ []) do
    options = [name: name] ++ operation_options(timeout_ms, client_options)

    case Operations.find_events_by_name(user_id, server_id, options) do
      {:ok, entries} ->
        {:ok, Enum.map(entries, &to_event_list_entry/1)}

      # The name is what the member typed: the line names the Discord
      # server and the user only.
      {:error, %Error{reason: reason} = error} ->
        call = %{
          action:
            "Finding the events by name of Discord server #{server_id} for Discord user " <>
              user_id,
          response: "EventListEntry list"
        }

        Logger.warning(
          failure_line(call, options[:base_url], without_arguments(error), timeout_ms)
        )

        {:error, if(may_pass?(reason), do: :unavailable, else: :rejected)}
    end
  end

  @impl true
  def list_events(server_id, person_id, page),
    do: list_events(server_id, person_id, page, @timeout_ms)

  @doc """
  Reads a page of a Discord server's events like `list_events/3`, giving
  up after `timeout_ms` milliseconds, with `client_options` as for
  `ping/2`.
  """
  @spec list_events(
          String.t(),
          String.t(),
          Server.event_list_page(),
          pos_integer(),
          keyword()
        ) :: {:ok, Bot.Discord.Domain.EventListPage.t()} | {:error, :unavailable | :rejected}
  def list_events(server_id, person_id, page, timeout_ms, client_options \\ []) do
    options =
      [acting_person_id: person_id] ++
        cursor(page) ++ operation_options(timeout_ms, client_options)

    case Operations.list_events(server_id, options) do
      {:ok, page} ->
        {:ok,
         %Bot.Discord.Domain.EventListPage{
           entries: Enum.map(page.events, &to_event_list_entry/1),
           has_older: page.has_older,
           has_newer: page.has_newer
         }}

      {:error, %Error{reason: reason} = error} ->
        call = %{
          action: "Listing the events of Discord server #{server_id} for Person #{person_id}",
          response: "EventListPage"
        }

        Logger.warning(failure_line(call, options[:base_url], error, timeout_ms))
        {:error, if(may_pass?(reason), do: :unavailable, else: :rejected)}
    end
  end

  # The page's cursor, as listEvents takes it: none for the first page.
  defp cursor(:first), do: []
  defp cursor({side, event_id}) when side in [:older_than, :newer_than], do: [{side, event_id}]

  @impl true
  def get_person_discord_account(person_id),
    do: get_person_discord_account(person_id, @timeout_ms)

  @doc """
  Reads a Person's Discord account like `get_person_discord_account/1`,
  giving up after `timeout_ms` milliseconds, with `client_options` as for
  `ping/2`.
  """
  @spec get_person_discord_account(String.t(), pos_integer(), keyword()) ::
          {:ok, String.t() | nil} | {:error, Server.read_failure()}
  def get_person_discord_account(person_id, timeout_ms, client_options \\ []) do
    # The follow reads no display name, so it decodes none: it works
    # against a server older than the display name as it did before.
    options = Keyword.put_new(client_options, :client, DiscordAccountOnly)

    with {:ok, account} <- read_discord_account(person_id, timeout_ms, options),
         do: {:ok, account.discord_user_id}
  end

  @impl true
  def get_person_discord_account_and_name(person_id),
    do: get_person_discord_account_and_name(person_id, @timeout_ms)

  @doc """
  Reads a Person's Discord account and display name like
  `get_person_discord_account_and_name/1`, giving up after `timeout_ms`
  milliseconds, with `client_options` as for `ping/2`.
  """
  @spec get_person_discord_account_and_name(String.t(), pos_integer(), keyword()) ::
          {:ok, Server.person_naming()} | {:error, Server.read_failure()}
  def get_person_discord_account_and_name(person_id, timeout_ms, client_options \\ []) do
    with {:ok, %PersonDiscordAccount{} = account} <-
           read_discord_account(person_id, timeout_ms, client_options),
         do:
           {:ok, %{discord_user_id: account.discord_user_id, display_name: account.display_name}}
  end

  # getPersonDiscordAccount, its answer decoded as the client in
  # `client_options` decodes it, a failure logged.
  defp read_discord_account(person_id, timeout_ms, client_options) do
    options = operation_options(timeout_ms, client_options)

    case Operations.get_person_discord_account(person_id, options) do
      {:ok, account} ->
        {:ok, account}

      {:error, %Error{reason: reason, details: details} = error} ->
        call = %{
          action: "Reading the Discord account of Person #{person_id}",
          response: "PersonDiscordAccount"
        }

        Logger.warning(failure_line(call, options[:base_url], error, timeout_ms))
        {:error, discord_account_failure(reason, details)}
    end
  end

  # Only the operation's own 404 says the Person is gone: a server older
  # than it answers a 404 without the reason, which is refused, so the
  # follow fails and is retried once the server is current, rather than
  # follow nobody.
  defp discord_account_failure(
         {:error_response, 404},
         %PersonDiscordAccountNotFound{errors: %{reason: "person_not_found"}}
       ),
       do: :not_found

  defp discord_account_failure({:error_response, 404}, _details), do: :rejected
  defp discord_account_failure(reason, _details), do: read_failure(reason)

  defp reader(nil), do: "for a reader acting for no Person"
  defp reader(person_id), do: "for Person #{person_id}"

  defp read_failure({:error_response, 404}), do: :not_found
  defp read_failure(reason), do: if(may_pass?(reason), do: :unavailable, else: :rejected)

  @impl true
  def retry_frozen_event(event_id), do: retry_frozen_event(event_id, @timeout_ms)

  @doc """
  Asks for the next retry of a frozen Event now like
  `retry_frozen_event/1`, giving up after `timeout_ms` milliseconds, with
  `client_options` as for `ping/2`. The Event is frozen for the consumer
  the domain event stream reads under, the bot's API client name.
  """
  @spec retry_frozen_event(String.t(), pos_integer(), keyword()) ::
          :ok | {:error, Error.reason()}
  def retry_frozen_event(event_id, timeout_ms, client_options \\ []) do
    options = operation_options(timeout_ms, client_options)

    # The generated spec types a 204 as :ok, while the transport returns
    # {:ok, nil} for its empty body: anything but an error is the 204.
    case Operations.retry_frozen_event(stream_consumer(), event_id, options) do
      {:error, %Error{reason: reason} = error} ->
        call = %{
          action: "Asking for the next retry of frozen Event #{event_id} now",
          response: "empty answer"
        }

        Logger.warning(failure_line(call, options[:base_url], error, timeout_ms))
        {:error, reason}

      _no_content ->
        :ok
    end
  end

  defp stream_consumer,
    do: Keyword.fetch!(Application.fetch_env!(:bot, :domain_event_stream), :consumer)

  @impl true
  def publish_event(event_id, request), do: publish_event(event_id, request, @timeout_ms)

  @doc """
  Publishes an event like `publish_event/2`, giving up after `timeout_ms`
  milliseconds, with `client_options` as for `ping/2`.
  """
  @spec publish_event(String.t(), Server.publish_request(), pos_integer(), keyword()) ::
          {:ok, Event.t()} | {:error, Server.publish_failure()}
  def publish_event(event_id, request, timeout_ms, client_options \\ []) do
    options = operation_options(timeout_ms, client_options)

    body = %PublishEventRequest{acting_person_id: request.person_id}

    case Operations.publish_event(event_id, body, options) do
      {:ok, event} ->
        {:ok, to_event(event)}

      {:error, %Error{reason: reason, details: details} = error} ->
        call = %{
          action: "Publishing event #{event_id} for Person #{request.person_id}",
          response: "Event"
        }

        Logger.warning(failure_line(call, options[:base_url], error, timeout_ms))
        {:error, publish_failure(reason, details)}
    end
  end

  # The 409 says which conflict it is, machine readably; a 409 without
  # that reason, which the spec does not describe, is refused otherwise.
  defp publish_failure({:error_response, 409}, %PublishEventConflict{errors: %{reason: reason}}),
    do: conflict(reason)

  defp publish_failure(reason, _details), do: read_failure(reason)

  defp conflict("not_a_draft"), do: :not_a_draft
  defp conflict("start_passed"), do: :start_passed
  defp conflict("no_forum_channel"), do: :no_forum_channel

  @impl true
  def cancel_event(event_id, request), do: cancel_event(event_id, request, @timeout_ms)

  @doc """
  Cancels an event like `cancel_event/2`, giving up after `timeout_ms`
  milliseconds, with `client_options` as for `ping/2`.
  """
  @spec cancel_event(String.t(), Server.cancel_request(), pos_integer(), keyword()) ::
          {:ok, Event.t()} | {:error, Server.cancel_failure()}
  def cancel_event(event_id, request, timeout_ms, client_options \\ []) do
    options = operation_options(timeout_ms, client_options)

    body = %CancelEventRequest{
      acting_person_id: request.person_id,
      only_while_draft: Map.get(request, :only_while_draft)
    }

    case Operations.cancel_event(event_id, body, options) do
      {:ok, event} ->
        {:ok, to_event(event)}

      {:error, %Error{reason: reason, details: details} = error} ->
        call = %{
          action: "Cancelling event #{event_id} for Person #{request.person_id}",
          response: "Event"
        }

        Logger.warning(failure_line(call, options[:base_url], error, timeout_ms))
        {:error, cancel_failure(reason, details)}
    end
  end

  # The 403 is the one the spec describes: the Person does not organize the
  # event. The 409 says which conflict it is, machine readably; a 409
  # without that reason, which the spec does not describe, is refused
  # otherwise.
  defp cancel_failure({:error_response, 403}, _details), do: :not_an_organizer

  defp cancel_failure({:error_response, 409}, %CancelEventConflict{
         errors: %{reason: "already_took_place"}
       }),
       do: :already_took_place

  defp cancel_failure({:error_response, 409}, %CancelEventConflict{
         errors: %{reason: "no_longer_a_draft"}
       }),
       do: :no_longer_a_draft

  defp cancel_failure(reason, _details), do: read_failure(reason)

  @impl true
  def set_place(event_id, request), do: set_place(event_id, request, @timeout_ms)

  @doc """
  Sets the place of an event like `set_place/2`, giving up after
  `timeout_ms` milliseconds, with `client_options` as for `ping/2`.
  """
  @spec set_place(String.t(), Server.set_place_request(), pos_integer(), keyword()) ::
          {:ok, Event.t()} | {:error, Server.set_place_failure()}
  def set_place(event_id, request, timeout_ms, client_options \\ []) do
    options = operation_options(timeout_ms, client_options)
    body = %SetPlaceRequest{acting_person_id: request.person_id, place: request.place}

    case Operations.set_place(event_id, body, options) do
      {:ok, event} ->
        {:ok, to_event(event)}

      # The line names the event and the Person, never the place the
      # request carried, which the member typed. Like any call's, its cause
      # quotes the start of an error answer's body, or of an answer it
      # cannot decode: the server's own never repeat the place, but a
      # malformed answer, holding the event, or a proxy's could.
      {:error, %Error{reason: reason, details: details} = error} ->
        call = %{
          action: "Setting the place of event #{event_id} for Person #{request.person_id}",
          response: "Event"
        }

        Logger.warning(failure_line(call, options[:base_url], error, timeout_ms))
        {:error, set_place_failure(reason, details)}
    end
  end

  # The 403 is the one the spec describes: the Person does not organize the
  # event. The 409 says which conflict it is, machine readably, and the
  # 422 which field it refused: the place, which the member can shorten,
  # or another, which they cannot put right. A 409 without a reason the
  # spec describes is refused otherwise.
  defp set_place_failure({:error_response, 403}, _details), do: :not_an_organizer

  defp set_place_failure({:error_response, 409}, %SetPlaceConflict{
         errors: %{reason: "already_took_place"}
       }),
       do: :already_took_place

  defp set_place_failure({:error_response, 409}, %SetPlaceConflict{
         errors: %{reason: "already_cancelled"}
       }),
       do: :already_cancelled

  defp set_place_failure({:error_response, 422}, %ValidationErrorResponse{errors: errors}) do
    case errors.fields do
      [%{pointer: "/place"} | _more] -> :place_too_long
      _other_fields -> :rejected
    end
  end

  defp set_place_failure(reason, _details), do: read_failure(reason)

  @impl true
  def set_date(event_id, request), do: set_date(event_id, request, @timeout_ms)

  @doc """
  Sets the date of an event like `set_date/2`, giving up after
  `timeout_ms` milliseconds, with `client_options` as for `ping/2`.
  """
  @spec set_date(String.t(), Server.set_date_request(), pos_integer(), keyword()) ::
          {:ok, Event.t()} | {:error, Server.set_date_failure()}
  def set_date(event_id, request, timeout_ms, client_options \\ []) do
    options = operation_options(timeout_ms, client_options)

    body = %SetDateRequest{
      acting_person_id: request.person_id,
      schedule: draft_schedule(request.schedule)
    }

    case Operations.set_date(event_id, body, options) do
      {:ok, event} ->
        {:ok, to_event(event)}

      {:error, %Error{reason: reason, details: details} = error} ->
        call = %{
          action: "Setting the date of event #{event_id} for Person #{request.person_id}",
          response: "Event"
        }

        Logger.warning(failure_line(call, options[:base_url], error, timeout_ms))
        {:error, set_date_failure(reason, details)}
    end
  end

  # The 403 is the one the spec describes: the Person does not organize the
  # event. The 409 says which conflict it is, machine readably, and the
  # 422 which field it refused: the time zone or the start, which the
  # member can put right, quoting the server's words on a refused start,
  # or another, which they cannot. A 409 without a reason the spec
  # describes is refused otherwise.
  @date_conflicts %{
    "not_published" => :not_published,
    "already_scheduled" => :already_scheduled,
    "already_took_place" => :already_took_place,
    "already_cancelled" => :already_cancelled
  }

  defp set_date_failure({:error_response, 403}, _details), do: :not_an_organizer

  defp set_date_failure({:error_response, 409}, %SetDateConflict{errors: %{reason: reason}})
       when is_map_key(@date_conflicts, reason),
       do: Map.fetch!(@date_conflicts, reason)

  defp set_date_failure({:error_response, 422}, %ValidationErrorResponse{errors: errors}),
    do: schedule_refusal(errors)

  defp set_date_failure(reason, _details), do: read_failure(reason)

  # The field of a stated schedule a 422 refused: the time zone or the
  # start, which the member can put right, quoting the server's words on
  # a refused start, or another, which they cannot.
  defp schedule_refusal(errors) do
    case errors.fields do
      [%{pointer: "/schedule/time_zone"} | _more] -> :unknown_time_zone
      [%{pointer: "/schedule/starts_at_local", message: why} | _more] -> {:refused_start, why}
      _other_fields -> :rejected
    end
  end

  @impl true
  def reschedule_event(event_id, request), do: reschedule_event(event_id, request, @timeout_ms)

  @doc """
  Reschedules an event like `reschedule_event/2`, giving up after
  `timeout_ms` milliseconds, with `client_options` as for `ping/2`.
  """
  @spec reschedule_event(String.t(), Server.reschedule_request(), pos_integer(), keyword()) ::
          {:ok, Event.t()} | {:error, Server.reschedule_failure()}
  def reschedule_event(event_id, request, timeout_ms, client_options \\ []) do
    options = operation_options(timeout_ms, client_options)

    body = %RescheduleEventRequest{
      acting_person_id: request.person_id,
      schedule: draft_schedule(request.schedule)
    }

    case Operations.reschedule_event(event_id, body, options) do
      {:ok, event} ->
        {:ok, to_event(event)}

      {:error, %Error{reason: reason, details: details} = error} ->
        call = %{
          action: "Rescheduling event #{event_id} for Person #{request.person_id}",
          response: "Event"
        }

        Logger.warning(failure_line(call, options[:base_url], error, timeout_ms))
        {:error, reschedule_failure(reason, details)}
    end
  end

  # As for setting the date: the 403 is the one the spec describes, the
  # 409 says which conflict it is, and the 422 which field it refused. A
  # 409 without a reason the spec describes is refused otherwise.
  @reschedule_conflicts %{
    "not_published" => :not_published,
    "not_scheduled" => :not_scheduled,
    "already_took_place" => :already_took_place,
    "already_cancelled" => :already_cancelled
  }

  defp reschedule_failure({:error_response, 403}, _details), do: :not_an_organizer

  defp reschedule_failure({:error_response, 409}, %RescheduleEventConflict{
         errors: %{reason: reason}
       })
       when is_map_key(@reschedule_conflicts, reason),
       do: Map.fetch!(@reschedule_conflicts, reason)

  defp reschedule_failure({:error_response, 422}, %ValidationErrorResponse{errors: errors}),
    do: schedule_refusal(errors)

  defp reschedule_failure(reason, _details), do: read_failure(reason)

  @impl true
  def declare_interest(event_id, person_id),
    do: declare_interest(event_id, person_id, @timeout_ms)

  @doc """
  Declares a Person's interest like `declare_interest/2`, giving up after
  `timeout_ms` milliseconds, with `client_options` as for `ping/2`. A
  failure is logged. Unlike drafting, whose idempotency key makes a
  repeat draft nothing, the call is never tried again: a timeout, a lost
  connection or a 5xx may come after the server committed it, and a retry
  could then land after a newer answer of the same member, a click on
  Going, and take them back to Interested. Such a failure is
  `:unavailable`, and the member's next click is their latest answer.
  """
  @spec declare_interest(String.t(), String.t(), pos_integer(), keyword()) ::
          :ok | {:error, Server.declare_interest_failure()}
  def declare_interest(event_id, person_id, timeout_ms, client_options \\ []) do
    options = operation_options(timeout_ms, client_options)
    body = %DeclareInterestRequest{acting_person_id: person_id}

    case Operations.declare_interest(event_id, body, options) do
      {:ok, _participation} ->
        :ok

      {:error, %Error{reason: reason, details: details} = error} ->
        call = %{
          action: "Declaring the interest of Person #{person_id} in event #{event_id}",
          response: "Participation"
        }

        Logger.warning(failure_line(call, options[:base_url], error, timeout_ms))
        {:error, declare_interest_failure(reason, details)}
    end
  end

  # The 409 says why the event takes no interest, machine readably; a 409
  # without that reason, which the spec does not describe, is refused
  # otherwise.
  defp declare_interest_failure(
         {:error_response, 409},
         %DeclareInterestConflict{errors: %{reason: reason}}
       ),
       do: interest_conflict(reason)

  defp declare_interest_failure(reason, _details), do: read_failure(reason)

  defp interest_conflict("not_published"), do: :not_published
  defp interest_conflict("no_longer_open"), do: :no_longer_open

  @impl true
  def confirm_attendance(event_id, person_id, drawn_for),
    do: confirm_attendance(event_id, person_id, drawn_for, @timeout_ms)

  @doc """
  Confirms a Person's attendance like `confirm_attendance/3`, giving up
  after `timeout_ms` milliseconds, with `client_options` as for `ping/2`.
  A failure is logged. The call is never tried again: a timeout, a lost
  connection or a 5xx may come after the server committed it, and a retry
  could then land after a newer answer of the same member, a click on
  Interested, and make them Going again. Such a failure is `:unavailable`,
  and the member's next click is their latest answer.
  """
  @spec confirm_attendance(String.t(), String.t(), pos_integer() | nil, pos_integer(), keyword()) ::
          :ok | {:error, Server.confirm_attendance_failure()}
  def confirm_attendance(event_id, person_id, drawn_for, timeout_ms, client_options \\ []) do
    options = operation_options(timeout_ms, client_options)

    body = %ConfirmAttendanceRequest{
      acting_person_id: person_id,
      expected_schedule_event_version: drawn_for
    }

    case Operations.confirm_attendance(event_id, body, options) do
      {:ok, _participation} ->
        :ok

      {:error, %Error{reason: reason, details: details} = error} ->
        call = %{
          action: "Confirming the attendance of Person #{person_id} at event #{event_id}",
          response: "Participation"
        }

        Logger.warning(failure_line(call, options[:base_url], error, timeout_ms))
        {:error, confirm_attendance_failure(reason, details)}
    end
  end

  # The 409 says why the Person cannot be Going, machine readably; a 409
  # without that reason, which the spec does not describe, is refused
  # otherwise.
  defp confirm_attendance_failure(
         {:error_response, 409},
         %ConfirmAttendanceConflict{errors: %{reason: reason}}
       ),
       do: attendance_conflict(reason)

  defp confirm_attendance_failure(reason, _details), do: read_failure(reason)

  defp attendance_conflict("not_published"), do: :not_published
  defp attendance_conflict("no_longer_open"), do: :no_longer_open
  defp attendance_conflict("not_scheduled"), do: :not_scheduled
  defp attendance_conflict("date_changed"), do: :date_changed
  defp attendance_conflict("not_on_roster"), do: :not_on_roster

  @impl true
  def decline_participation(event_id, person_id, drawn_for),
    do: decline_participation(event_id, person_id, drawn_for, @timeout_ms)

  @doc """
  Declines a Person's participation like `decline_participation/3`,
  giving up after `timeout_ms` milliseconds, with `client_options` as for
  `ping/2`. A failure is logged. The call is never tried again: a
  timeout, a lost connection or a 5xx may come after the server committed
  it, and a retry could then land after a newer answer of the same
  member, a click on Interested, and make them Declined again. Such a
  failure is `:unavailable`, and the member's next click is their latest
  answer.
  """
  @spec decline_participation(
          String.t(),
          String.t(),
          pos_integer() | nil,
          pos_integer(),
          keyword()
        ) :: :ok | {:error, Server.decline_participation_failure()}
  def decline_participation(event_id, person_id, drawn_for, timeout_ms, client_options \\ []) do
    options = operation_options(timeout_ms, client_options)

    body = %DeclineParticipationRequest{
      acting_person_id: person_id,
      expected_schedule_event_version: drawn_for
    }

    case Operations.decline_participation(event_id, body, options) do
      {:ok, _participation} ->
        :ok

      {:error, %Error{reason: reason, details: details} = error} ->
        call = %{
          action: "Declining the participation of Person #{person_id} in event #{event_id}",
          response: "Participation"
        }

        Logger.warning(failure_line(call, options[:base_url], error, timeout_ms))
        {:error, decline_participation_failure(reason, details)}
    end
  end

  # The 409 says why the event takes no decline, machine readably; a 409
  # without that reason, which the spec does not describe, is refused
  # otherwise.
  defp decline_participation_failure(
         {:error_response, 409},
         %DeclineParticipationConflict{errors: %{reason: reason}}
       ),
       do: decline_conflict(reason)

  defp decline_participation_failure(reason, _details), do: read_failure(reason)

  defp decline_conflict("not_published"), do: :not_published
  defp decline_conflict("no_longer_open"), do: :no_longer_open
  defp decline_conflict("date_changed"), do: :date_changed
  defp decline_conflict("withdrawn"), do: :withdrawn

  @impl true
  def withdraw_participation(event_id, person_id),
    do: withdraw_participation(event_id, person_id, @timeout_ms)

  @doc """
  Withdraws a participant like `withdraw_participation/2`, giving up after
  `timeout_ms` milliseconds, with `client_options` as for `ping/2`. A
  failure is logged. The call is never tried again: a timeout, a lost
  connection or a 5xx may come after the server committed it, and a retry
  could then land after a newer answer of the same member, a click on
  Interested, and make them Withdrawn again. Such a failure is
  `:unavailable`, and the member's next click is their latest answer.
  """
  @spec withdraw_participation(String.t(), String.t(), pos_integer(), keyword()) ::
          :ok | {:error, Server.withdraw_participation_failure()}
  def withdraw_participation(event_id, person_id, timeout_ms, client_options \\ []) do
    options = operation_options(timeout_ms, client_options)
    body = %WithdrawParticipationRequest{acting_person_id: person_id}

    case Operations.withdraw_participation(event_id, body, options) do
      {:ok, _participation} ->
        :ok

      {:error, %Error{reason: reason, details: details} = error} ->
        call = %{
          action: "Withdrawing Person #{person_id} from event #{event_id}",
          response: "Participation"
        }

        Logger.warning(failure_line(call, options[:base_url], error, timeout_ms))
        {:error, withdraw_participation_failure(reason, details)}
    end
  end

  # The 409 says why the Person cannot withdraw, machine readably; a 409
  # without that reason, which the spec does not describe, is refused
  # otherwise.
  defp withdraw_participation_failure(
         {:error_response, 409},
         %WithdrawParticipationConflict{errors: %{reason: reason}}
       ),
       do: withdraw_conflict(reason)

  defp withdraw_participation_failure(reason, _details), do: read_failure(reason)

  defp withdraw_conflict("not_published"), do: :not_published
  defp withdraw_conflict("no_longer_open"), do: :no_longer_open
  defp withdraw_conflict("not_on_roster"), do: :not_on_roster

  @impl true
  def record_forum_post(event_id, post_id), do: record_forum_post(event_id, post_id, @timeout_ms)

  @doc """
  Records an event's forum post like `record_forum_post/2`, giving up
  after `timeout_ms` milliseconds, with `client_options` as for `ping/2`.
  """
  @spec record_forum_post(String.t(), String.t(), pos_integer(), keyword()) ::
          {:ok, Event.t()} | {:error, Server.record_failure()}
  def record_forum_post(event_id, post_id, timeout_ms, client_options \\ []) do
    options = operation_options(timeout_ms, client_options)
    body = %RecordEventForumPostRequest{post_id: post_id}

    case Operations.record_event_forum_post(event_id, body, options) do
      {:ok, event} ->
        {:ok, to_event(event)}

      {:error, %Error{reason: reason} = error} ->
        call = %{
          action: "Recording forum post #{post_id} of event #{event_id}",
          response: "Event"
        }

        level = if reason == {:error_response, 409}, do: :info, else: :warning
        Logger.log(level, failure_line(call, options[:base_url], error, timeout_ms))
        {:error, record_failure(reason)}
    end
  end

  # Another post recorded first is the race DrawEventPost settles, so its
  # 409 above is logged as information, every other failure as a warning.
  defp record_failure({:error_response, 409}), do: :conflict
  defp record_failure(reason), do: read_failure(reason)

  @impl true
  def new_event_defaults(user_id, server_id),
    do: new_event_defaults(user_id, server_id, @brief_timeout_ms)

  @doc """
  Reads a new event's defaults like `new_event_defaults/2`, giving up after
  `timeout_ms` milliseconds, with `client_options` as for `ping/2`.
  """
  @spec new_event_defaults(String.t(), String.t() | nil, pos_integer(), keyword()) ::
          {:ok, Server.new_event_defaults()} | {:error, Error.reason()}
  def new_event_defaults(user_id, server_id, timeout_ms, client_options \\ []) do
    options = [discord_server_id: server_id] ++ operation_options(timeout_ms, client_options)

    case Operations.get_new_event_defaults(user_id, options) do
      {:ok, %NewEventDefaults{time_zone: time_zone, has_forum_channel: forum_channel?}} ->
        {:ok, %{time_zone: time_zone, forum_channel?: forum_channel?}}

      {:error, %Error{reason: reason} = error} ->
        call = %{
          action: "Reading the new event defaults of Discord user #{user_id}",
          response: "NewEventDefaults"
        }

        Logger.warning(failure_line(call, options[:base_url], error, timeout_ms))
        {:error, reason}
    end
  end

  @impl true
  def draft_again_defaults(user_id, event_id),
    do: draft_again_defaults(user_id, event_id, @brief_timeout_ms)

  @doc """
  Reads what drafting again prefills like `draft_again_defaults/2`, giving
  up after `timeout_ms` milliseconds, with `client_options` as for
  `ping/2`.
  """
  @spec draft_again_defaults(String.t(), String.t(), pos_integer(), keyword()) ::
          {:ok, Server.draft_again_defaults()} | {:error, Server.draft_again_failure()}
  def draft_again_defaults(user_id, event_id, timeout_ms, client_options \\ []) do
    options = operation_options(timeout_ms, client_options)

    case Operations.get_draft_again_defaults(user_id, event_id, options) do
      {:ok, %DraftAgainDefaults{} = defaults} ->
        {:ok,
         %{
           title: defaults.title,
           description: defaults.description,
           mode: to_mode(defaults.mode),
           duration_minutes: defaults.duration_minutes,
           time_zone: defaults.time_zone
         }}

      {:error, %Error{reason: reason, details: details} = error} ->
        call = %{
          action:
            "Reading what drafting again from event #{event_id} prefills for Discord user " <>
              user_id,
          response: "DraftAgainDefaults"
        }

        Logger.warning(failure_line(call, options[:base_url], error, timeout_ms))
        {:error, draft_again_failure(reason, details)}
    end
  end

  # The 409 says the event is no longer a draft, machine readably; a 409
  # without that reason, which the spec does not describe, is refused
  # otherwise.
  defp draft_again_failure(
         {:error_response, 409},
         %DraftAgainDefaultsConflict{errors: %{reason: "not_a_draft"}}
       ),
       do: :not_a_draft

  defp draft_again_failure(reason, _details), do: read_failure(reason)

  @impl Bot.Discord.Infrastructure.StreamCheckpoints
  def load_stream_checkpoint(consumer, connection) do
    options = stream_options(connection)

    case Operations.get_consumer_position(consumer, options) do
      {:ok, %ConsumerPositionResponse{position: position}} ->
        {:ok, position}

      {:error, %Error{reason: reason} = error} ->
        call = %{
          action: "Loading the domain event stream's checkpoint of consumer #{consumer}",
          response: "ConsumerPositionResponse",
          serves: "serves no stream checkpoints"
        }

        Logger.warning(failure_line(call, options[:base_url], error, options[:timeout]))
        {:error, reason}
    end
  end

  # The server's event as plain data, for the inner layers.
  defp to_event(%Janus.Client.Event{} = event) do
    %Event{
      event_id: event.event_id,
      title: event.title,
      description: event.description,
      status: event.status,
      mode: to_mode(event.mode),
      schedule: to_schedule(event.schedule),
      place: event.place,
      discord_server_id: event.discord_server_id,
      forum_post: to_forum_post(event.forum_post),
      organizers: Enum.map(event.organizers, &to_organizer/1),
      interested_count: event.participation_counts.interested,
      going_count: event.participation_counts.going,
      declined_count: event.participation_counts.declined,
      frozen: event.frozen,
      schedule_event_version: event.schedule_event_version
    }
  end

  # A crashed request's details are the crash formatted with its
  # arguments, the query holding the name among them: the line says it
  # crashed and nothing more.
  defp without_arguments(%Error{reason: :request_crashed} = error), do: %{error | details: nil}
  defp without_arguments(error), do: error

  defp to_event_list_entry(%EventListEntry{} = entry) do
    %Bot.Discord.Domain.EventListEntry{
      event_id: entry.event_id,
      title: entry.title,
      status: entry.status,
      mode: to_mode(entry.mode),
      schedule: to_schedule(entry.schedule),
      participation_status: entry.participation_status
    }
  end

  defp to_mode("fixed_date"), do: :fixed_date
  defp to_mode("call_for_interest"), do: :call_for_interest

  defp to_forum_post(nil), do: nil

  defp to_forum_post(%EventForumPost{} = forum_post) do
    %Bot.Discord.Domain.EventForumPost{
      forum_channel_id: forum_post.forum_channel_id,
      post_id: forum_post.post_id
    }
  end

  defp to_organizer(%EventOrganizer{} = organizer) do
    %Bot.Discord.Domain.EventOrganizer{
      person_id: organizer.person_id,
      display_name: organizer.display_name,
      discord_user_id: organizer.discord_user_id
    }
  end

  defp to_roster_participant(%RosterParticipant{} = participant) do
    %Bot.Discord.Domain.RosterParticipant{
      person_id: participant.person_id,
      display_name: participant.display_name,
      discord_user_id: participant.discord_user_id,
      status: participant.status
    }
  end

  defp to_schedule(nil), do: nil

  defp to_schedule(%EventSchedule{} = schedule) do
    %Bot.Discord.Domain.EventSchedule{
      starts_at: schedule.starts_at,
      ends_at: schedule.ends_at,
      time_zone: schedule.time_zone,
      duration_minutes: schedule.duration_minutes,
      tentative: schedule.tentative
    }
  end

  @impl Bot.Discord.Infrastructure.StreamCheckpoints
  def save_stream_checkpoint(consumer, position, connection) do
    options = stream_options(connection)
    request = %SaveConsumerPositionRequest{position: position}

    case Operations.save_consumer_position(consumer, request, options) do
      {:ok, %ConsumerPositionResponse{}} ->
        :ok

      {:error, %Error{reason: reason} = error} ->
        call = %{
          action:
            "Saving the domain event stream's checkpoint of consumer #{consumer} " <>
              "(position #{position})",
          response: "ConsumerPositionResponse",
          serves: "serves no stream checkpoints"
        }

        log_save_failure(reason, failure_line(call, options[:base_url], error, options[:timeout]))
        {:error, reason}
    end
  end

  @impl Bot.Discord.Infrastructure.StreamCheckpoints
  def reset_stream_checkpoint(consumer, connection) do
    options = stream_options(connection)

    # The generated spec types a 204 as :ok, while the transport returns
    # {:ok, nil} for its empty body: anything but an error is the 204.
    case Operations.reset_consumer_position(consumer, options) do
      {:error, %Error{reason: reason} = error} ->
        call = %{
          action: "Clearing the domain event stream's checkpoint of consumer #{consumer}",
          response: "empty answer",
          serves: "serves no stream checkpoints"
        }

        Logger.warning(failure_line(call, options[:base_url], error, options[:timeout]))
        {:error, reason}

      _no_content ->
        :ok
    end
  end

  @doc """
  How long each call of the domain event stream (loading, saving or
  clearing its checkpoint, reporting a crash or a replay, freezing an
  Event or holding back a stream message) may take, in ms, before it gives
  up, unless its connection carries a `:timeout` of its own.
  """
  # Its value is a module attribute, which the spec does not pin.
  @dialyzer {:no_underspecs, stream_call_timeout: 0}
  @spec stream_call_timeout() :: pos_integer()
  def stream_call_timeout, do: @timeout_ms

  @impl Bot.Discord.Infrastructure.ParkedStreamMessages
  def report_stream_crash(consumer, position, error, connection) do
    options = stream_options(connection)
    request = %ReportStreamCrashRequest{position: position, error: within_error_limit(error)}

    case Operations.report_stream_crash(consumer, request, options) do
      {:ok, %StreamCrashResponse{crashes: crashes, parked: parked}} ->
        {:ok, %{crashes: crashes, parked: parked}}

      {:error, %Error{reason: reason} = error} ->
        call = %{
          action:
            "Reporting the crash of the domain event stream of consumer #{consumer} at " <>
              "position #{position}",
          response: "StreamCrashResponse",
          serves: "parks no stream messages"
        }

        Logger.error(failure_line(call, options[:base_url], error, options[:timeout]))
        {:error, reason}
    end
  end

  @impl Bot.Discord.Infrastructure.ParkedStreamMessages
  def report_replay(consumer, position, replay, outcome, connection) do
    options = stream_options(connection)

    # The generated spec types a 204 as :ok, while the transport returns
    # {:ok, nil} for its empty body: anything but an error is the 204.
    case Operations.report_parked_stream_message_replay(
           consumer,
           position,
           replay_request(replay, outcome),
           options
         ) do
      # A Janus admin asked for the replay again since: the server keeps the
      # newer replay, whose outcome settles it. Routine, and not tried again.
      {:error, %Error{reason: {:error_response, 409} = reason}} ->
        Logger.info(
          "The server refused the outcome of replay #{replay} of the parked stream message " <>
            "of consumer #{consumer} at position #{position}: a Janus admin asked for it " <>
            "again since, so the newer replay's outcome settles it."
        )

        {:error, reason}

      {:error, %Error{reason: reason} = error} ->
        call = %{
          action:
            "Reporting the outcome of replay #{replay} of the parked stream message of " <>
              "consumer #{consumer} at position #{position}",
          response: "empty answer"
        }

        Logger.error(failure_line(call, options[:base_url], error, options[:timeout]))
        {:error, reason}

      _no_content ->
        :ok
    end
  end

  @impl Bot.Discord.Infrastructure.FrozenEvents
  def freeze_event(consumer, position, event_id, error, connection) do
    options = stream_options(connection)

    request = %FreezeEventRequest{
      position: position,
      event_id: event_id,
      error: within_error_limit(error)
    }

    case Operations.freeze_event(consumer, request, options) do
      {:ok, %FreezeEventResponse{}} ->
        :ok

      {:error, %Error{reason: reason} = error} ->
        call = %{
          action: "Freezing Event #{event_id} for consumer #{consumer} at position #{position}",
          response: "FreezeEventResponse",
          serves: "freezes no Events"
        }

        Logger.error(failure_line(call, options[:base_url], error, options[:timeout]))
        {:error, reason}
    end
  end

  @impl Bot.Discord.Infrastructure.FrozenEvents
  def hold_stream_message(consumer, position, event_id, connection) do
    options = stream_options(connection)
    request = %HoldStreamMessageRequest{position: position, event_id: event_id}

    case Operations.hold_stream_message(consumer, request, options) do
      {:ok, %HoldStreamMessageResponse{outcome: "held"}} ->
        {:ok, :held}

      {:ok, %HoldStreamMessageResponse{outcome: "not_frozen"}} ->
        {:ok, :not_frozen}

      {:error, %Error{reason: reason} = error} ->
        call = %{
          action:
            "Holding back the stream message at position #{position} of consumer " <>
              "#{consumer}, about Event #{event_id}",
          response: "HoldStreamMessageResponse",
          serves: "holds back no stream messages"
        }

        Logger.error(failure_line(call, options[:base_url], error, options[:timeout]))
        {:error, reason}
    end
  end

  # The server refuses an error past @max_error_length characters, which it
  # counts as graphemes, as String.length/1 does: a longer one keeps its
  # start, where the exception and the first frames are, and ends with
  # @cut_mark, within the limit.
  defp within_error_limit(error) do
    if String.length(error) > @max_error_length do
      String.slice(error, 0, @max_error_length - String.length(@cut_mark)) <> @cut_mark
    else
      error
    end
  end

  defp replay_request(replay, :handled),
    do: %ReportParkedStreamMessageReplayRequest{outcome: "handled", replay: replay}

  defp replay_request(replay, {:failed, error}),
    do: %ReportParkedStreamMessageReplayRequest{
      outcome: "failed",
      replay: replay,
      error: within_error_limit(error)
    }

  # A refused save (a 4xx other than 408 and 429, whether the operation
  # lists it or not: another database's position, a consumer not the
  # token's, a server that serves no checkpoints) is not tried again, and
  # the checkpoint stays behind until a later save succeeds, so it is an
  # error. Anything else is the server away, failing for a moment or
  # asking to try later, and the stream saves again: a warning.
  defp log_save_failure(reason, line) do
    if StreamCheckpoints.refused?(reason), do: Logger.error(line), else: Logger.warning(line)
  end

  # The options of a call the domain event stream makes: its own base URL
  # and API token, which it got when it started, and the timeout its
  # connection carries, `stream_call_timeout/0` when it carries none, as
  # the stream's own does (a test whose server answers gives a long one).
  defp stream_options(connection) do
    [
      base_url: Keyword.fetch!(connection, :base_url),
      api_token: Keyword.fetch!(connection, :api_token),
      timeout: Keyword.get(connection, :timeout, @timeout_ms)
    ]
  end

  # What a rerun of /setup can fix, a failure that may pass (the server
  # not answering, failing on its side, a 5xx as during a deploy, giving up
  # waiting for the request, 408, or limiting the rate, 429), apart from
  # what only whoever runs the bot can: a refused token, or a request the
  # server refused or answered in a way the bot does not expect. A 403 is
  # the server's role check, which a Discord server admin's own run
  # settles.
  defp save_failure({:error_response, 401}), do: :unauthorized
  defp save_failure({:error_response, 403}), do: :not_discord_server_admin
  defp save_failure(reason), do: if(may_pass?(reason), do: :unreachable, else: :rejected)

  # The roles this bot knows, one atom each. The server may ship a role
  # before the bot learns it: the bot leaves it out, logged at debug, as it
  # holds no meaning here yet.
  defp known_roles(roles), do: Enum.flat_map(roles, &known_role/1)

  defp known_role("discord_server_admin"), do: [:discord_server_admin]

  defp known_role(role) do
    Logger.debug("Left out the role #{inspect(role)}, which this bot does not know.")
    []
  end

  # Absent, not null, when the member acts outside any Discord server: the
  # encoder leaves out an optional field that is nil.
  defp server_context(%DiscordMember{server_id: nil}), do: nil

  defp server_context(%DiscordMember{
         server_id: server_id,
         discord_server_admin?: discord_server_admin?
       }),
       do: %DiscordServerContext{
         discord_server_id: server_id,
         administrator: discord_server_admin?
       }

  # The options every operation gets: where the server is, the bot's API
  # token, the timeout and, for a call made while an interaction is handled,
  # the request ID that names it, then the caller's `client_options`.
  defp operation_options(timeout_ms, client_options) do
    base_url = Application.get_env(:bot, :server_base_url)
    api_token = Application.get_env(:bot, :server_api_token)

    [base_url: base_url, api_token: api_token, timeout: timeout_ms] ++
      request_id_options(Logger.metadata()[:interaction_id]) ++ client_options
  end

  # The interaction handling names the interaction in the Logger metadata
  # of the process that handles it (see InteractionLog). The server logs
  # the request under the ID, so its lines of every call the interaction
  # makes can be matched with the bot's.
  defp request_id_options(nil = _interaction_id), do: []

  defp request_id_options(interaction_id),
    do: [request_id: "discord-interaction-#{interaction_id}"]

  # One failure line for every call to the server: what was asked (the
  # call's action), and why it failed. The response schema names what the
  # answer should have been.
  defp failure_line(call, _base_url, %Error{reason: :missing_base_url}, _timeout_ms),
    do: "#{call.action} failed: no server base URL is configured (SERVER_BASE_URL)."

  defp failure_line(call, base_url, error, timeout_ms),
    do: "#{call.action} at #{base_url} failed: #{cause(call, error, timeout_ms)}."

  defp cause(_call, %Error{reason: :unreachable, details: exception}, _timeout_ms),
    do: "the server is unreachable (#{Exception.message(exception)})"

  defp cause(_call, %Error{reason: :request_crashed, details: nil}, _timeout_ms),
    do: "the request crashed"

  defp cause(_call, %Error{reason: :request_crashed, details: details}, _timeout_ms),
    do: "the request crashed: #{details}"

  defp cause(_call, %Error{reason: :timeout}, timeout_ms),
    do: "it did not answer within #{timeout_ms} ms"

  # A server that serves no checkpoints, or parks no stream messages,
  # answers their paths with 404: one older than the bot, or not the Janus
  # server at all.
  defp cause(%{serves: serves_nothing}, %Error{reason: {:unexpected_status, 404}}, _timeout_ms) do
    "it answered with status 404: the server #{serves_nothing}, so it is older than the bot, " <>
      "or SERVER_BASE_URL is not the Janus server"
  end

  defp cause(_call, %Error{reason: {:unexpected_status, status}}, _timeout_ms),
    do: "it answered with status #{status}"

  # Members see the same Down reply as for any failure; the log says what to
  # fix.
  defp cause(_call, %Error{reason: {:error_response, 401}}, _timeout_ms),
    do: "the server rejected the bot's API token (401); check SERVER_API_TOKEN"

  defp cause(_call, %Error{reason: {:error_response, status}, details: details}, _timeout_ms),
    do: "it answered with status #{status}: #{inspect_details(details)}"

  defp cause(call, %Error{reason: :invalid_body, details: details}, _timeout_ms),
    do:
      "its answer is not the #{call.response} the API spec describes: #{inspect_details(details)}"

  defp cause(_call, %Error{reason: :unsupported_type, details: details}, _timeout_ms),
    do: "the client cannot decode a type the API spec uses: #{inspect_details(details)}"

  # The body a proxy answers with may be a whole error page, written on
  # every ping: the log keeps its start.
  defp inspect_details(details), do: inspect(details, limit: 50, printable_limit: 500)
end
