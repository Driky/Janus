defmodule ServerWeb.Schemas.DateChosenData do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DomainEvent

  OpenApiSpex.schema(
    DomainEvent.data_schema(
      "DateChosenData",
      "The payload of a DateChosen domain event.",
      %{
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The event whose date was chosen."
        },
        date_poll_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The date poll the chosen date option belongs to."
        },
        option_id: %Schema{
          type: :string,
          format: :uuid,
          description:
            "The date option chosen, one of the poll's: the event is scheduled with its start and the poll's duration and time zone."
        },
        person_id: %Schema{
          type: :string,
          format: :uuid,
          nullable: true,
          description:
            "The PersonId of the organizer who picked the date, or null when no Person acted: auto-accept chose the clear leader at the poll deadline."
        }
      }
    ),
    struct?: false,
    derive?: false
  )
end
