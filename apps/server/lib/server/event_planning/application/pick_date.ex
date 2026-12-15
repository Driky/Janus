defmodule Server.EventPlanning.Application.PickDate do
  @moduledoc """
  Picks the date of an event from its current date poll, for one of its
  organizers, fixing it for good: the event becomes scheduled with the
  start of the date option they pick and the poll's duration and time
  zone. Any date option of the poll may be picked, whatever its tally and
  whether or not anyone voted, while the poll is open, which closes it, or
  once it is closed.

  It records `DatePollClosed`, reason `pick`, when the poll was open, then
  `DateChosen`, then `EventScheduled`, in one transaction, in which the
  repository freezes the tally of the poll it closes to the ballots of the
  participants on the roster then. The bot reads the `EventScheduled` from
  the domain event stream as it reads a set date's
  (`Server.EventPlanning.Application.SetDate`): it draws the event's post
  and asks everyone interested to confirm.

  The pick is refused, recording nothing, in this order: an event the
  acting Person may not see is not found (`:not_found`), a draft being
  private to its organizers; then what
  `Server.EventPlanning.Domain.Event.pick_date/5` refuses.

  Only an organizer of the event picks its date, so this context asks the
  Identity and Access context nothing, not even whether the acting Person
  exists, which the web layer checks.

  A write that commits between the read and this one (another pick, a set
  date, a cancel, a close or an opening of a poll) makes the repository
  refuse the pick, rather than be overwritten, and it is decided again from
  what is stored: refused as one made after it would be, or stored, closing
  the poll only if it is open. So two picks at once record one
  `EventScheduled`, the other one being refused as scheduled already, a pick
  racing the poll's deadline records one `DatePollClosed`, and a pick from a
  poll that a new one replaced is refused, its date option not being the
  current poll's. The decision is made again as often as the write loses,
  with no cap, as for a set date: each round follows a change another
  request committed.
  """

  alias Server.EventPlanning.Domain.DatePoll
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId

  @typedoc """
  The event, the acting Person and the date option they pick, by its ID as
  sent.
  """
  @type input :: %{
          event_id: String.t(),
          acting_person_id: String.t(),
          option_id: String.t()
        }

  @typedoc "Why a pick was refused."
  @type error ::
          :not_found
          | :not_an_organizer
          | :not_published
          | :already_scheduled
          | :already_took_place
          | :already_cancelled
          | :no_poll
          | DatePoll.choose_error()

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`, and `polls`, one of
  `Server.EventPlanning.Domain.DatePollRepository`, at `now`, the current
  instant.
  """
  @spec run(module(), module(), input(), DateTime.t()) :: {:ok, Event.t()} | {:error, error()}
  def run(events, polls, input, now) do
    acting_person_id = PersonId.new!(input.acting_person_id)

    with {:ok, event_id} <- event_id(input.event_id),
         do: pick(events, polls, event_id, input.option_id, acting_person_id, now)
  end

  # Decided again from what is stored when the store refuses the pick (see
  # the moduledoc for why this ends). The poll picked from is the event's
  # current one, the one its organizers see. The poll closed is its open
  # one, the same but for one case: an opening that waited while another
  # poll was opened with a later ID, then closed, leaves its poll open
  # behind the current one
  # (`c:Server.EventPlanning.Domain.DatePollRepository.open_on/1`), and no
  # poll stays open on a scheduled event.
  defp pick(events, polls, event_id, option_id, acting_person_id, now) do
    with {:ok, event} <- events.fetch(event_id),
         :ok <- may_see(event, acting_person_id),
         {:ok, scheduled, chosen_poll, recorded} <-
           Event.pick_date(event, current(polls, event_id), option_id, acting_person_id, now) do
      {closed_poll, closes} = DatePoll.close_with_event(polls.open_on(event_id), :pick)

      case events.pick_date(scheduled, closed_poll, chosen_poll, closes ++ recorded) do
        {:ok, stored} ->
          {:ok, stored}

        {:error, :changed_since_read} ->
          pick(events, polls, event_id, option_id, acting_person_id, now)
      end
    end
  end

  # The event's current poll, nil while none was ever opened on it.
  defp current(polls, event_id) do
    case polls.current(event_id) do
      {:ok, poll} -> poll
      {:error, :not_found} -> nil
    end
  end

  # A draft the Person does not organize answers as a missing event would:
  # telling them apart would reveal it.
  defp may_see(event, acting_person_id) do
    if Event.visible_to?(event, acting_person_id), do: :ok, else: {:error, :not_found}
  end

  # No event has an ID that is no EventId.
  defp event_id(event_id) do
    case EventId.new(event_id) do
      {:ok, event_id} -> {:ok, event_id}
      {:error, {:invalid, _message}} -> {:error, :not_found}
    end
  end
end
