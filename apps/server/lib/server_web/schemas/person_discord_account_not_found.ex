defmodule ServerWeb.Schemas.PersonDiscordAccountNotFound do
  @moduledoc false

  require OpenApiSpex

  alias ServerWeb.Schemas.ReasonedError

  # getPersonDiscordAccount's 404 only: the ErrorResponse's shape, plus a
  # reason that tells a Person gone apart from the 404 of a server without
  # the route, which a client must not take for one.
  OpenApiSpex.schema(
    ReasonedError.schema(
      "PersonDiscordAccountNotFound",
      "No Person has the PersonId: the ErrorResponse's shape, with a machine-readable reason. A 404 without it, such as one from a server older than this operation, does not say the Person is gone.",
      ["person_not_found"],
      "person_not_found: no Person has the PersonId (a merge of two Persons will leave one gone)."
    ),
    struct?: false,
    derive?: false
  )
end
