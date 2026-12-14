defmodule ServerWeb.Schemas.PickDateConflict do
  @moduledoc false

  require OpenApiSpex

  alias ServerWeb.Schemas.ReasonedError

  # pickDate's 409 only: the ErrorResponse's shape, plus a reason a client
  # tells the conflicts apart by.
  OpenApiSpex.schema(
    ReasonedError.schema(
      "PickDateConflict",
      "Why the date could not be picked, nothing being recorded: the ErrorResponse's shape, with a machine-readable reason.",
      [
        "not_published",
        "no_poll",
        "already_scheduled",
        "already_took_place",
        "already_cancelled",
        "option_passed"
      ],
      "not_published: the event is a draft. no_poll: the event is gauging interest, no date poll ever opened on it: its date is set with setDate. already_scheduled: the event's date is fixed already, by a pick, auto-accept or a set date; it moves by a reschedule (rescheduleEvent). already_took_place: the event took place, is settling up or done. already_cancelled: the event is cancelled. option_passed: the start of the date option picked has passed, so the event cannot be scheduled with it, as a set date in the past is refused; the organizers pick another, set a date directly or open a new poll."
    ),
    struct?: false,
    derive?: false
  )
end
