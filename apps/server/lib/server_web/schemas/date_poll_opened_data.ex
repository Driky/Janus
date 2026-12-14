defmodule ServerWeb.Schemas.DatePollOpenedData do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DomainEvent

  OpenApiSpex.schema(
    DomainEvent.data_schema(
      "DatePollOpenedData",
      "The payload of a DatePollOpened domain event.",
      %{
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The event the date poll was opened on."
        },
        date_poll_id: %Schema{
          type: :string,
          format: :uuid,
          description:
            "The date poll opened, the event's current poll from now on: a consumer reads it with getDatePoll, and tells by this ID whether a later poll replaced it since."
        },
        person_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The PersonId of the organizer who opened the poll."
        }
      }
    ),
    struct?: false,
    derive?: false
  )
end
