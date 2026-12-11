defmodule ServerWeb.Schemas.InterestDeclared do
  @moduledoc false

  require OpenApiSpex

  alias ServerWeb.Schemas.{DomainEvent, InterestDeclaredData}

  # A struct, so that casting an envelope shows which variant it resolved to.
  OpenApiSpex.schema(
    DomainEvent.variant_schema(
      "InterestDeclared",
      "A Person declared interest in a published event: they are on its roster, Interested. A RosterChanged follows it, in the same transaction.",
      InterestDeclaredData,
      :event
    ),
    derive?: false
  )
end
