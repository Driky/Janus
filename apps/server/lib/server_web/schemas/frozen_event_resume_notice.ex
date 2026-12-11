defmodule ServerWeb.Schemas.FrozenEventResumeNotice do
  @moduledoc """
  The data of an `event: resumed` message of the domain event stream: an
  Event frozen for the stream's consumer resumed, so the consumer redraws
  it, since nothing else would. The message has no `id`, so no client's
  position moves. No operation returns it, so `ServerWeb.ApiSpec` lists it
  among the components, where the drift check covers it.
  """

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "FrozenEventResumeNotice",
      description:
        "The data of an `event: resumed` message of the domain event stream (`streamDomainEvents`): an Event frozen for the requesting client resumed, every stream message held back for it handled or dismissed, so the client redraws the Event from current state. Sent once per resume, with no `id`, so it moves no `Last-Event-ID`; the client reports nothing.",
      type: :object,
      properties: %{
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The Event that resumed (its EventId)."
        }
      },
      required: [:event_id],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
