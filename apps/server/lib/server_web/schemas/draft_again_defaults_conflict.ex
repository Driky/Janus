defmodule ServerWeb.Schemas.DraftAgainDefaultsConflict do
  @moduledoc false

  require OpenApiSpex

  alias ServerWeb.Schemas.ReasonedError

  # getDraftAgainDefaults's 409 only: the ErrorResponse's shape, plus a
  # reason, as publishEvent's 409 has, though with the one reason this
  # operation answers, so a client is promised no reason it never gets.
  OpenApiSpex.schema(
    ReasonedError.schema(
      "DraftAgainDefaultsConflict",
      "Why the form cannot be prefilled from the event: the ErrorResponse's shape, with a machine-readable reason.",
      ["not_a_draft"],
      "not_a_draft: the event is no longer a draft, already published or cancelled, so nobody drafts again from it."
    ),
    struct?: false,
    derive?: false
  )
end
