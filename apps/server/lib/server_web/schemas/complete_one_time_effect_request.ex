defmodule ServerWeb.Schemas.CompleteOneTimeEffectRequest do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "CompleteOneTimeEffectRequest",
      description:
        "A one-time effect of a domain event about an Event that a run of the consumer claimed and has done whole.",
      type: :object,
      properties: %{
        effect: %Schema{
          type: :string,
          pattern: "^[a-z][a-z0-9_]{0,63}$",
          description: "The effect's name, as the consumer named it in its claim."
        },
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The Event the domain event is about (its EventId)."
        },
        event_version: %Schema{
          type: :integer,
          minimum: 1,
          description: "The Event version the domain event produced."
        }
      },
      required: [:effect, :event_id, :event_version],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
