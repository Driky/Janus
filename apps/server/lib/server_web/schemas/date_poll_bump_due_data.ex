defmodule ServerWeb.Schemas.DatePollBumpDueData do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DomainEvent

  OpenApiSpex.schema(
    DomainEvent.data_schema(
      "DatePollBumpDueData",
      "The payload of a DatePollBumpDue domain event.",
      %{
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The event whose date poll a bump is due for."
        },
        date_poll_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The date poll the bump is for: no bump is posted once it is closed."
        }
      }
    ),
    struct?: false,
    derive?: false
  )
end
