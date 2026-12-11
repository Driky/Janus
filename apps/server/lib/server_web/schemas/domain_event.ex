defmodule ServerWeb.Schemas.DomainEvent do
  @moduledoc """
  The envelope of every domain event the server publishes: a `oneOf` of the
  variants below, keyed by their `type` property.

  The list of variants is the single place a domain event is registered:
  the `oneOf`, the discriminator's mapping and `ServerWeb.ApiSpec`'s
  components all derive from it, so adding a domain event means writing
  its variant module and adding it here.
  """

  @behaviour OpenApiSpex.Schema

  alias OpenApiSpex.{Discriminator, Schema}

  alias ServerWeb.Schemas.{
    EventCancelled,
    EventDrafted,
    EventPublished,
    EventTookPlace,
    InterestDeclared,
    RosterChanged
  }

  @title "DomainEvent"
  @discriminator_property "type"
  @variants [
    RosterChanged,
    EventCancelled,
    EventDrafted,
    EventPublished,
    EventTookPlace,
    InterestDeclared
  ]

  # Built at runtime rather than with OpenApiSpex.schema/2: the variants'
  # titles come from their own schemas.
  @impl OpenApiSpex.Schema
  def schema do
    %Schema{
      title: @title,
      description:
        "A domain event the server publishes, one of the variants below, told apart by `type`. A consumer skips a type it does not know yet, since the server deploys before its clients.",
      type: :object,
      oneOf: @variants,
      discriminator: %Discriminator{
        propertyName: @discriminator_property,
        mapping: Map.new(@variants, &mapping_entry/1)
      }
    }
  end

  @doc """
  The schema of one variant, as `OpenApiSpex.schema/2` takes it: the fields
  every domain event carries, with `type` fixed to the variant's `title`
  (the discriminator value equals the schema's name), and `data`, the
  variant's own payload, a schema module built with `data_schema/3`.
  """
  @spec variant_schema(String.t(), String.t(), module()) :: map()
  def variant_schema(title, description, data_module) do
    %{
      title: title,
      description: description,
      type: :object,
      properties: %{
        type: %Schema{
          type: :string,
          enum: [title],
          description: "Which domain event this is; always #{title} for this one."
        },
        id: %Schema{
          type: :string,
          format: :uuid,
          description:
            "Unique to this domain event, and the same on every delivery of it: the key a consumer deduplicates on, since delivery is at least once. Not the stream's position, the SSE `id` a client sends back as `Last-Event-ID`."
        },
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description:
            "The Event this domain event is about (its EventId), the same as its data's event_id: at envelope level, so a consumer groups the stream messages of one Event, such as to hold back an Event's later domain events behind a failed one, without reading the payload."
        },
        occurred_at: %Schema{
          type: :string,
          format: :"date-time",
          description: "When the change happened, in RFC 3339."
        },
        data: data_module
      },
      required: [:type, :id, :event_id, :occurred_at, :data],
      additionalProperties: false
    }
  end

  @doc """
  The schema of a variant's `data`, as `OpenApiSpex.schema/2` takes it,
  with every property required and no other allowed. Payloads carry IDs and
  plain facts only: a consumer reloads what it needs.
  """
  @spec data_schema(String.t(), String.t(), %{atom() => Schema.t()}) :: map()
  def data_schema(title, description, properties) do
    %{
      title: title,
      description: description,
      type: :object,
      properties: properties,
      required: properties |> Map.keys() |> Enum.sort(),
      additionalProperties: false
    }
  end

  @doc """
  The `type` of every variant, the values a client can decode: a domain
  event of any other type has no place on the wire.
  """
  @spec types() :: [String.t()]
  def types, do: Enum.map(@variants, &type/1)

  defp mapping_entry(variant) do
    title = type(variant)
    {title, "#/components/schemas/#{title}"}
  end

  # A variant's type equals its schema's title.
  defp type(variant), do: variant.schema().title
end
