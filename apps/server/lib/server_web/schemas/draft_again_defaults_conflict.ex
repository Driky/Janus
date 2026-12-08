defmodule ServerWeb.Schemas.DraftAgainDefaultsConflict do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  # getDraftAgainDefaults's 409 only: the ErrorResponse's shape, plus a
  # reason, as publishEvent's 409 has, though with the one reason this
  # operation answers, so a client is promised no reason it never gets.
  OpenApiSpex.schema(
    %{
      title: "DraftAgainDefaultsConflict",
      description:
        "Why the form cannot be prefilled from the event: the ErrorResponse's shape, with a machine-readable reason.",
      type: :object,
      properties: %{
        errors: %Schema{
          type: :object,
          properties: %{
            detail: %Schema{type: :string, description: "Why, in words."},
            reason: %Schema{
              type: :string,
              enum: ["not_a_draft"],
              description:
                "not_a_draft: the event is no longer a draft, already published or cancelled, so nobody drafts again from it."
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
