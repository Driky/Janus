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
    AttendanceConfirmed,
    AvailabilityChanged,
    AvailabilitySubmitted,
    DateChosen,
    DatePollBumpDue,
    DatePollClosed,
    DatePollOpened,
    EventArchived,
    EventCancelled,
    EventDrafted,
    EventPublished,
    EventRescheduled,
    EventScheduled,
    EventTookPlace,
    InterestDeclared,
    ParticipantWithdrew,
    ParticipationDeclined,
    PlaceSet,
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
    InterestDeclared,
    AttendanceConfirmed,
    ParticipationDeclined,
    PlaceSet,
    EventArchived,
    EventScheduled,
    ParticipantWithdrew,
    EventRescheduled,
    DatePollOpened,
    AvailabilitySubmitted,
    AvailabilityChanged,
    DatePollClosed,
    DateChosen,
    DatePollBumpDue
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

  `about` says whether the domain event is about an Event (`:event`), as
  every one is so far, or about none (`:no_event`). A variant about an
  Event also requires `event_id`, the Event's ID at envelope level, and
  `event_version`, the Event version the domain event produced; one about
  none has neither property at all, so the contract says exactly what
  each variant carries.
  """
  @spec variant_schema(String.t(), String.t(), module(), :event | :no_event) :: map()
  def variant_schema(title, description, data_module, about) do
    {about_properties, about_required} = about_event(about)

    %{
      title: title,
      description: description,
      type: :object,
      properties:
        Map.merge(
          %{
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
            occurred_at: %Schema{
              type: :string,
              format: :"date-time",
              description: "When the change happened, in RFC 3339."
            },
            data: data_module
          },
          about_properties
        ),
      required: [:type, :id] ++ about_required ++ [:occurred_at, :data],
      additionalProperties: false
    }
  end

  defp about_event(:event) do
    event_id = %Schema{
      type: :string,
      format: :uuid,
      description:
        "The Event this domain event is about (its EventId), the same as its data's event_id: at envelope level, so a consumer groups the stream messages of one Event, such as to hold back an Event's later domain events behind a failed one, without reading the payload."
    }

    event_version = %Schema{
      type: :integer,
      minimum: 1,
      description:
        "The Event version this domain event produced: the domain events recorded about an Event are numbered 1, 2, 3... in the order the Event changed, whatever order the stream sends them in. A consumer that already handled a higher version of the Event receives this one late; one past the next version it expects follows versions it has not seen, which the server held back or parked, or which it handled before a restart."
    }

    {%{event_id: event_id, event_version: event_version}, [:event_id, :event_version]}
  end

  defp about_event(:no_event), do: {%{}, []}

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
  The schema of a schedule a payload carries, as `EventScheduledData`
  first wrote it: the start as a UTC instant, the IANA time zone it was
  stated in and the duration, described by `description`.
  """
  @spec schedule_schema(String.t()) :: Schema.t()
  def schedule_schema(description) do
    %Schema{
      type: :object,
      description: description,
      properties: %{
        starts_at: %Schema{
          type: :string,
          format: :"date-time",
          description: "The instant the event starts, in UTC (RFC 3339, with Z)."
        },
        time_zone: %Schema{
          type: :string,
          description:
            "The IANA time zone its organizer stated the start in, such as Europe/Paris."
        },
        duration_minutes: %Schema{
          type: :integer,
          minimum: 1,
          maximum: 43_200,
          description: "How long the event lasts, in minutes."
        }
      },
      required: [:duration_minutes, :starts_at, :time_zone],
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
