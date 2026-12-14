defmodule ServerWeb.Schemas.SetPlaceConflict do
  @moduledoc false

  require OpenApiSpex

  alias ServerWeb.Schemas.ReasonedError

  # setPlace's 409 only: the ErrorResponse's shape, plus a reason a client
  # tells the conflicts apart by. Every other operation keeps the
  # ErrorResponse as it is.
  OpenApiSpex.schema(
    ReasonedError.schema(
      "SetPlaceConflict",
      "Why the place of the event could not be set, nothing being recorded: the ErrorResponse's shape, with a machine-readable reason.",
      ["already_took_place", "already_cancelled"],
      "already_took_place: the event took place, is settling up or done. already_cancelled: the event is cancelled. The place is set only before Took place, and not once the event is off."
    ),
    struct?: false,
    derive?: false
  )
end
