defmodule ServerWeb.Schemas.ClaimOneTimeEffectRequest do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "ClaimOneTimeEffectRequest",
      description:
        "A run of the consumer about to do a one-time effect of a domain event about an Event (the bot's confirm request of an EventScheduled or an EventRescheduled), asking whether it may, and for how long it holds the effect.",
      type: :object,
      properties: %{
        effect: %Schema{
          type: :string,
          pattern: "^[a-z][a-z0-9_]{0,63}$",
          description:
            "The effect's name, as the consumer names it (the bot's confirm request is confirm_request), so that two effects of one domain event are claimed apart."
        },
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description:
            "The Event the domain event is about (its EventId), as its envelope's event_id names it."
        },
        event_version: %Schema{
          type: :integer,
          minimum: 1,
          description:
            "The Event version the domain event produced, as its envelope's event_version names it: with event_id, it names exactly that domain event."
        },
        claimant: %Schema{
          type: :string,
          minLength: 1,
          maxLength: 64,
          description:
            "The run that claims: an opaque name of 1 to 64 characters it makes up once per run, unique to it, which the server only compares: a claim by the run that holds the effect answers resumed, so a run that tries once more after a failure that may pass is not held off by its own claim."
        },
        lease_seconds: %Schema{
          type: :integer,
          minimum: 1,
          maximum: 3600,
          description:
            "How long the claim holds the effect from now, in seconds, past which another run may resume it. It is the consumer's to choose: it outlasts the longest the run may take, with a margin for its last requests to land."
        }
      },
      required: [:effect, :event_id, :event_version, :claimant, :lease_seconds],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
