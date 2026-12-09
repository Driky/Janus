defmodule ServerWeb.Schemas.RosterChangedData do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DomainEvent

  OpenApiSpex.schema(
    DomainEvent.data_schema(
      "RosterChangedData",
      "The payload of a RosterChanged domain event.",
      %{
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The event whose roster changed."
        }
      }
    ),
    struct?: false,
    derive?: false
  )
end
