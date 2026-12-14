defmodule ServerWeb.Schemas.CancelEventConflict do
  @moduledoc false

  require OpenApiSpex

  alias ServerWeb.Schemas.ReasonedError

  # cancelEvent's 409 only: the ErrorResponse's shape, plus a reason a
  # client tells the conflicts apart by. Every other operation keeps
  # the ErrorResponse as it is.
  OpenApiSpex.schema(
    ReasonedError.schema(
      "CancelEventConflict",
      "Why the event could not be cancelled, nothing being recorded: the ErrorResponse's shape, with a machine-readable reason.",
      ["already_took_place", "no_longer_a_draft"],
      "already_took_place: the event took place, is settling up or done, and Cancelled is reachable only before Took place. no_longer_a_draft: the cancel was given only while the event is a draft (only_while_draft), and it was published since."
    ),
    struct?: false,
    derive?: false
  )
end
