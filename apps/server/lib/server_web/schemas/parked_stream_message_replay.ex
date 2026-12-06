defmodule ServerWeb.Schemas.ParkedStreamMessageReplay do
  @moduledoc """
  The data of an `event: replay` message of the domain event stream: a
  parked stream message a Janus admin asked to replay, handed to its
  consumer again out of the stream's order. The message has no `id`, so no
  client's position moves. No operation returns it, so `ServerWeb.ApiSpec`
  lists it among the components, where the drift check covers it.
  """

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DomainEvent

  OpenApiSpex.schema(
    %{
      title: "ParkedStreamMessageReplay",
      description:
        "The data of an `event: replay` message of the domain event stream (`streamDomainEvents`): a parked stream message a Janus admin asked to replay, sent to its consumer once, out of the stream's order. The message has no `id`, so it moves no `Last-Event-ID`; the consumer keeps its position, dispatches the domain event (even one it handled before) and reports the outcome with `reportParkedStreamMessageReplay`.",
      type: :object,
      properties: %{
        position: %Schema{
          type: :string,
          description:
            "The opaque position token of the parked stream message, to report the replay's outcome with. It is not a position to resume from."
        },
        replay: %Schema{
          type: :integer,
          minimum: 1,
          description:
            "The number of this replay of the parked stream message (1 for the first a Janus admin asked for, 2 for the next). The consumer echoes it with the outcome, so that the late outcome of an earlier replay never settles a newer one."
        },
        domain_event: DomainEvent
      },
      required: [:position, :replay, :domain_event],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
