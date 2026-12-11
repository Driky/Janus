defmodule Server.EventPlanning.Application.CancelEvent do
  @moduledoc """
  Cancels an event, for one of its organizers: it is off. Cancelled is
  reachable from any status before Took place, a draft included. It
  records `EventCancelled` in the same transaction, which the bot reads
  from the domain event stream to draw the event's forum post as
  cancelled: tagged Cancelled, closed and locked.

  A cancel is refused, recording nothing, in this order: an event the
  acting Person may not see is not found (`:not_found`), a draft being
  private to its organizers, as for publishing; a Person who does not
  organize the event is refused (`:not_an_organizer`), whatever their role
  in its Discord server; and an event that took place, is settling up or
  done is refused (`:already_took_place`). An event cancelled already is
  answered as it is, and nothing is recorded, so a retried click is
  harmless.

  Only an organizer of the event cancels it: being Discord server admin of
  its Discord server makes nobody an organizer, so this context asks the
  Identity and Access context nothing, not even whether the acting Person
  exists, which the web layer checks.

  The repository stores the cancel only while the stored event is still
  before Took place and not cancelled, in one conditional statement: of
  two cancels at once, the second finds the event cancelled, records
  nothing and is answered with it, as a retried click is. A cancel racing
  a publish of the same draft cancels it either way, before or after the
  publish, and is answered with the event as stored: when the publish
  commits in between, a published event, cancelled, with the forum
  channel the publish fixed, which every reader sees and whose post the
  bot draws, never the draft as it read it.

  A cancel given only while a draft (`only_while_draft`), the one an
  organizer confirmed while the event was private, is also refused,
  recording nothing, once the event was published (`:no_longer_a_draft`),
  checked last: cancelling it would be public, which they never agreed
  to. The repository then stores it only while the stored event is still
  a draft, so a publish that commits between the read and the write
  leaves it refused as well, never a published event cancelled.
  """

  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId

  @typedoc """
  The event to cancel, and the acting Person, and, optionally, whether
  the cancel was consented to only while the event is a draft
  (`only_while_draft`, false when left out).
  """
  @type input :: %{
          required(:event_id) => String.t(),
          required(:acting_person_id) => String.t(),
          optional(:only_while_draft) => boolean()
        }

  @typedoc "Why a cancel was refused."
  @type error :: :not_found | :not_an_organizer | :already_took_place | :no_longer_a_draft

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`.
  """
  @spec run(module(), input()) :: {:ok, Event.t()} | {:error, error()}
  def run(events, input) do
    acting_person_id = PersonId.new!(input.acting_person_id)
    options = [only_while_draft: Map.get(input, :only_while_draft, false)]

    with {:ok, event_id} <- event_id(input.event_id),
         {:ok, event} <- events.fetch(event_id),
         :ok <- may_see(event, acting_person_id),
         {:ok, cancelled, recorded} <- Event.cancel(event, acting_person_id, options) do
      store(events, cancelled, recorded, acting_person_id, options)
    end
  end

  # An event cancelled already records nothing, and nothing changes.
  defp store(_events, cancelled, [], _acting_person_id, _options), do: {:ok, cancelled}

  defp store(events, cancelled, recorded, acting_person_id, options) do
    case events.cancel(cancelled, recorded, options) do
      {:ok, stored} -> {:ok, stored}
      {:error, :not_cancellable} -> as_it_is(events, cancelled.id, acting_person_id, options)
    end
  end

  # Another cancel stored its own first, between the read above and the
  # write, or the event moved on past where it may be cancelled: read
  # again, the cancel is answered as the event now says, recording
  # nothing. The event read again is cancelled already, or past Took
  # place: the repository refused the cancel because the stored event was
  # one of those, and an event never leaves them, so cancelling it again
  # records nothing or is refused. Events are never deleted, so it is
  # found; a repository that answered it missing would find no event to
  # cancel either.
  defp as_it_is(events, event_id, acting_person_id, options) do
    case events.fetch(event_id) do
      {:ok, event} ->
        case Event.cancel(event, acting_person_id, options) do
          {:ok, as_it_is, []} -> {:ok, as_it_is}
          {:error, reason} -> {:error, reason}
        end

      {:error, :not_found} ->
        {:error, :not_found}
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
