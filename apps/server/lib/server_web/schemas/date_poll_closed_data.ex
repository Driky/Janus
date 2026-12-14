defmodule ServerWeb.Schemas.DatePollClosedData do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DatePollValues
  alias ServerWeb.Schemas.DomainEvent

  OpenApiSpex.schema(
    DomainEvent.data_schema(
      "DatePollClosedData",
      "The payload of a DatePollClosed domain event.",
      %{
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The event whose date poll was closed."
        },
        date_poll_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The date poll closed."
        },
        reason: %Schema{
          type: :string,
          enum: DatePollValues.closed_reasons(),
          description:
            "Why the poll closed, whichever came first. deadline: the poll deadline passed, and the scheduler closed it; when no date was chosen then, the organizers are sent the poll-closed notice. organizer: an organizer closed it early, without picking. pick: an organizer picked the date while it was open. set_date: an organizer set the event's date directly while it was open. cancel: the event was cancelled while it was open."
        }
      }
    ),
    struct?: false,
    derive?: false
  )
end
