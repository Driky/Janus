defmodule Bot.Discord.Domain.Event do
  @moduledoc """
  An event as the server lets the reader see it, as plain data: its ID, a
  UUID, its title and description, its status in the lifecycle as the
  server names it (`draft`, `scheduled`, ...), its mode, `:fixed_date` or
  `:call_for_interest`, its schedule, nil while it has no start yet (a
  call for interest's schedule is a tentative date), its place, nil while none is set, the Discord server
  it belongs to, its forum post reference, nil for a draft, its
  organizers, in order, how many participants are Interested in it, how
  many are Going, its attendees: the headcount, while plus-ones do not
  exist, how many are Declined, having answered Can't make it,
  whether it is frozen: the bot holds back its domain events behind a
  failed critical handler, so its updates are paused while a problem is
  fixed, and the number of its date, `schedule_event_version`: the Event
  version of the domain event that set the moment it is scheduled for,
  the one people confirm Going for, nil while it is not scheduled or was
  scheduled before the server kept it. A confirm request asks only for
  that domain event, and the Going and Can't make it the bot draws for it
  carry it. While it picks a date it has no schedule and carries its
  current date poll, `date_poll`, which its cards show where they show a
  date; in every other status it carries none.
  """

  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.EventOrganizer
  alias Bot.Discord.Domain.EventSchedule

  @enforce_keys [:event_id, :title, :description, :status, :mode, :schedule]
  defstruct @enforce_keys ++
              [
                place: nil,
                discord_server_id: nil,
                forum_post: nil,
                organizers: [],
                interested_count: 0,
                going_count: 0,
                declined_count: 0,
                frozen: false,
                schedule_event_version: nil,
                date_poll: nil
              ]

  @typedoc """
  How the event starts: a fixed date, or a call for interest, to see who
  would come before the date is fixed, whose date, if any, is tentative.
  """
  @type mode :: :fixed_date | :call_for_interest

  @type t :: %__MODULE__{
          event_id: String.t(),
          title: String.t(),
          description: String.t(),
          status: String.t(),
          mode: mode(),
          schedule: EventSchedule.t() | nil,
          place: String.t() | nil,
          discord_server_id: String.t() | nil,
          forum_post: EventForumPost.t() | nil,
          organizers: [EventOrganizer.t()],
          interested_count: non_neg_integer(),
          going_count: non_neg_integer(),
          declined_count: non_neg_integer(),
          frozen: boolean(),
          schedule_event_version: pos_integer() | nil,
          date_poll: DatePoll.t() | nil
        }

  # The statuses whose post ends closed and locked, only moderators writing
  # in it again: an event off, or over for good.
  @closed_for_good ["cancelled", "done"]

  @doc """
  Whether the post of `event` must end closed and locked whenever it is
  drawn: the event is cancelled, off, or done, over for good.
  """
  @spec post_closed_for_good?(t()) :: boolean()
  def post_closed_for_good?(%__MODULE__{status: status}), do: status in @closed_for_good

  @doc "Whether the Person `person_id` is one of the organizers of `event`."
  @spec organized_by?(t(), String.t()) :: boolean()
  def organized_by?(%__MODULE__{organizers: organizers}, person_id),
    do: Enum.any?(organizers, &(&1.person_id == person_id))

  @doc """
  Whether `current`, the event `read` read again, is where it was: in the
  same status, with the same current date poll, open or closed as it was.
  When it is not, a card drawn from `read` shows a state that is over,
  such as a date poll still asking for votes.
  """
  @spec same_state?(t(), t()) :: boolean()
  def same_state?(%__MODULE__{} = read, %__MODULE__{} = current),
    do: state(read) == state(current)

  defp state(%__MODULE__{status: status, date_poll: nil}), do: {status, nil}

  defp state(%__MODULE__{status: status, date_poll: poll}),
    do: {status, {poll.date_poll_id, poll.status}}

  @doc """
  When the event was created, in Unix milliseconds: the server's EventId
  is a UUIDv7, whose first 48 bits are its creation time.
  """
  @spec created_at(t()) :: integer()
  def created_at(%__MODULE__{event_id: event_id}) do
    <<high::binary-size(8), "-", low::binary-size(4), _rest::binary>> = event_id
    String.to_integer(high <> low, 16)
  end
end
