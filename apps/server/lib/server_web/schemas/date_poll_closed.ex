defmodule ServerWeb.Schemas.DatePollClosed do
  @moduledoc false

  require OpenApiSpex

  alias ServerWeb.Schemas.{DatePollClosedData, DomainEvent}

  # A struct, so that casting an envelope shows which variant it resolved to.
  OpenApiSpex.schema(
    DomainEvent.variant_schema(
      "DatePollClosed",
      "The event's date poll was closed, once and for good: no vote is taken afterwards. Recorded once per poll, in the transaction of what closed it and before that change's own domain events.",
      DatePollClosedData,
      :event
    ),
    derive?: false
  )
end
