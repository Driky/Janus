defmodule ServerWeb.Schemas.DeclareInterestConflict do
  @moduledoc false

  require OpenApiSpex

  alias ServerWeb.Schemas.ReasonedError

  # declareInterest's 409 only: the ErrorResponse's shape, plus a reason a
  # client tells the conflicts apart by. Every other operation keeps
  # the ErrorResponse as it is.
  OpenApiSpex.schema(
    ReasonedError.schema(
      "DeclareInterestConflict",
      "Why the event takes no interest, nothing being recorded: the ErrorResponse's shape, with a machine-readable reason.",
      ["not_published", "no_longer_open"],
      "not_published: the event is a draft, which only its organizers see, and takes no interest until it is published. no_longer_open: the event took place, is settling up, done or cancelled, and takes no more interest."
    ),
    struct?: false,
    derive?: false
  )
end
