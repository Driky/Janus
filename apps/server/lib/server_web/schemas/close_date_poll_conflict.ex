defmodule ServerWeb.Schemas.CloseDatePollConflict do
  @moduledoc false

  require OpenApiSpex

  alias ServerWeb.Schemas.ReasonedError

  # closeDatePoll's 409 only: the ErrorResponse's shape, plus a reason a client
  # tells the conflicts apart by. A poll closed already is no conflict: it is answered as it is.
  OpenApiSpex.schema(
    ReasonedError.schema(
      "CloseDatePollConflict",
      "Why the event's date poll could not be closed, nothing being recorded: the ErrorResponse's shape, with a machine-readable reason.",
      ["not_published", "no_poll", "poll_changed"],
      "not_published: the event is a draft. no_poll: no date poll was ever opened on the event. poll_changed: the poll named is not the event's current one, another having been opened since it closed. A poll closed already is no conflict: it answers 200 with the poll as it is, and records nothing."
    ),
    struct?: false,
    derive?: false
  )
end
