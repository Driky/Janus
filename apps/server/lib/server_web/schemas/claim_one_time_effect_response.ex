defmodule ServerWeb.Schemas.ClaimOneTimeEffectResponse do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "ClaimOneTimeEffectResponse",
      description: "What the server answered a run that claimed a one-time effect.",
      type: :object,
      properties: %{
        claim: %Schema{
          type: :string,
          enum: ["first", "resumed", "held", "completed"],
          description:
            "first: no run claimed the effect before, so none can have done any of it; the run holds it now and does it whole, without looking for what was done. resumed: a run claimed it and never completed it, and its lease is over (or the run is the one that claimed it); the run holds it now, and may find part of the effect done, so it does only what is missing. held: another run holds it and its lease is not over; it may be doing it right now, so this run does nothing of it and fails, to be retried. completed: a run did it whole; this run does nothing of it."
        },
        first_claimed_at: %Schema{
          type: :string,
          format: :"date-time",
          description:
            "With resumed only: when a run first claimed the effect, at the server's database time, the earliest any of it can have been done, so the run looks for what was done from then on."
        }
      },
      required: [:claim],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
