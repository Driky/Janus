defmodule ServerWeb.Schemas.FreezeEventRequest do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.StreamPosition

  OpenApiSpex.schema(
    %{
      title: "FreezeEventRequest",
      description:
        "A critical handler of the consumer failed on the stream message at a position, a domain event about an Event: the consumer asks the server to freeze that Event, holding back its stream messages from this one on.",
      type: :object,
      properties: %{
        position: %Schema{
          type: :string,
          pattern: StreamPosition.pattern(),
          description:
            "The opaque position token of the stream message a critical handler failed on, as the stream sent it as the message's id, read as the stream reads Last-Event-ID."
        },
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description:
            "The Event the stream message is about (its EventId), as its envelope's event_id names it."
        },
        error: %Schema{
          type: :string,
          minLength: 1,
          maxLength: 8000,
          description:
            "Why the critical handlers failed, naming each, formatted by the consumer without any domain event's payload, at most 8000 characters: the server truncates nothing, so the consumer cuts a longer one short."
        }
      },
      required: [:position, :event_id, :error],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
