defmodule ServerWeb.Schemas.PersonDiscordAccountNotFound do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  # getPersonDiscordAccount's 404 only: the ErrorResponse's shape, plus a
  # reason that tells a Person gone apart from the 404 of a server without
  # the route, which a client must not take for one.
  OpenApiSpex.schema(
    %{
      title: "PersonDiscordAccountNotFound",
      description:
        "No Person has the PersonId: the ErrorResponse's shape, with a machine-readable reason. A 404 without it, such as one from a server older than this operation, does not say the Person is gone.",
      type: :object,
      properties: %{
        errors: %Schema{
          type: :object,
          properties: %{
            detail: %Schema{type: :string, description: "Why, in words."},
            reason: %Schema{
              type: :string,
              enum: ["person_not_found"],
              description:
                "person_not_found: no Person has the PersonId (a merge of two Persons will leave one gone)."
            }
          },
          required: [:detail, :reason],
          additionalProperties: false
        }
      },
      required: [:errors],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
