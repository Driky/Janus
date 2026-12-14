defmodule ServerWeb.Schemas.DomainEventTest do
  use ExUnit.Case, async: true

  alias OpenApiSpex.{Cast, Discriminator, Reference, Schema}
  alias ServerWeb.ApiSpec
  alias ServerWeb.Schemas.DomainEvent

  @schemas_ref "#/components/schemas/"
  @domain_event_ref %Reference{"$ref": @schemas_ref <> "DomainEvent"}

  # The domain event stream's operation references the envelope, which
  # brings it and its variants into the spec's components for the clients to
  # be generated from.
  test "the spec holds the DomainEvent envelope, a oneOf of its variants keyed by type" do
    envelope_name = "DomainEvent"
    roster_changed_ref = "#/components/schemas/RosterChanged"
    event_cancelled_ref = "#/components/schemas/EventCancelled"
    event_drafted_ref = "#/components/schemas/EventDrafted"
    event_published_ref = "#/components/schemas/EventPublished"
    event_took_place_ref = "#/components/schemas/EventTookPlace"
    interest_declared_ref = "#/components/schemas/InterestDeclared"
    attendance_confirmed_ref = "#/components/schemas/AttendanceConfirmed"
    participation_declined_ref = "#/components/schemas/ParticipationDeclined"
    place_set_ref = "#/components/schemas/PlaceSet"
    event_archived_ref = "#/components/schemas/EventArchived"
    event_scheduled_ref = "#/components/schemas/EventScheduled"
    participant_withdrew_ref = "#/components/schemas/ParticipantWithdrew"
    event_rescheduled_ref = "#/components/schemas/EventRescheduled"
    date_poll_opened_ref = "#/components/schemas/DatePollOpened"
    availability_submitted_ref = "#/components/schemas/AvailabilitySubmitted"
    availability_changed_ref = "#/components/schemas/AvailabilityChanged"
    date_poll_closed_ref = "#/components/schemas/DatePollClosed"
    date_chosen_ref = "#/components/schemas/DateChosen"
    date_poll_bump_due_ref = "#/components/schemas/DatePollBumpDue"

    expected_discriminator = %Discriminator{
      propertyName: "type",
      mapping: %{
        "RosterChanged" => roster_changed_ref,
        "EventCancelled" => event_cancelled_ref,
        "EventDrafted" => event_drafted_ref,
        "EventPublished" => event_published_ref,
        "EventTookPlace" => event_took_place_ref,
        "InterestDeclared" => interest_declared_ref,
        "AttendanceConfirmed" => attendance_confirmed_ref,
        "ParticipationDeclined" => participation_declined_ref,
        "PlaceSet" => place_set_ref,
        "EventArchived" => event_archived_ref,
        "EventScheduled" => event_scheduled_ref,
        "ParticipantWithdrew" => participant_withdrew_ref,
        "EventRescheduled" => event_rescheduled_ref,
        "DatePollOpened" => date_poll_opened_ref,
        "AvailabilitySubmitted" => availability_submitted_ref,
        "AvailabilityChanged" => availability_changed_ref,
        "DatePollClosed" => date_poll_closed_ref,
        "DateChosen" => date_chosen_ref,
        "DatePollBumpDue" => date_poll_bump_due_ref
      }
    }

    envelope = ApiSpec.spec().components.schemas[envelope_name]

    variant_refs = for %Reference{"$ref": ref} <- envelope.oneOf, do: ref

    assert variant_refs == [
             roster_changed_ref,
             event_cancelled_ref,
             event_drafted_ref,
             event_published_ref,
             event_took_place_ref,
             interest_declared_ref,
             attendance_confirmed_ref,
             participation_declined_ref,
             place_set_ref,
             event_archived_ref,
             event_scheduled_ref,
             participant_withdrew_ref,
             event_rescheduled_ref,
             date_poll_opened_ref,
             availability_submitted_ref,
             availability_changed_ref,
             date_poll_closed_ref,
             date_chosen_ref,
             date_poll_bump_due_ref
           ]

    assert envelope.discriminator == expected_discriminator
  end

  # The spec is the clients' only documentation of a domain event. A
  # property that references a schema is described by that schema, since
  # OpenAPI 3.0 ignores the siblings of a $ref.
  test "the envelope, every variant, its data and their properties are described" do
    schemas = ApiSpec.spec().components.schemas
    envelope = schemas["DomainEvent"]

    variants =
      for %Reference{} = ref <- envelope.oneOf, do: Reference.resolve_schema(ref, schemas)

    data = for variant <- variants, do: Reference.resolve_schema(variant.properties.data, schemas)

    undescribed =
      for schema <- [envelope | variants ++ data],
          {name, %OpenApiSpex.Schema{} = described} <- [{:schema, schema} | properties(schema)],
          is_nil(described.description),
          do: {schema.title, name}

    assert variants != []
    assert undescribed == []
  end

  # The domain event stream sends only the types a client can decode, so it
  # needs the variants' types from the one list that defines them.
  test "types/0 lists every variant's type, the values the discriminator maps" do
    mapping = ApiSpec.spec().components.schemas["DomainEvent"].discriminator.mapping

    assert Enum.sort(DomainEvent.types()) == mapping |> Map.keys() |> Enum.sort()
  end

  # open_api_spex follows the discriminator: it reads `type`, casts the value
  # against the variant the mapping names, and returns that variant's struct.
  # The variants come from the envelope's oneOf, so a new domain event gets
  # this test with no edit here, its `data` built from its payload schema.
  for %Reference{"$ref": "#/components/schemas/" <> type} <-
        ApiSpec.spec().components.schemas["DomainEvent"].oneOf do
    test "casts a valid #{type} envelope to that variant" do
      type = unquote(type)
      id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
      occurred_at = "2026-12-05T10:00:00Z"
      expected_occurred_at = ~U[2026-12-05 10:00:00Z]
      event_version = 3

      spec = ApiSpec.spec()
      variant = spec.components.schemas[type]
      data_schema = Reference.resolve_schema(variant.properties.data, spec.components.schemas)
      data = sample_data(data_schema, spec)
      # The payload as its own schema casts it: the envelope must carry it
      # through unchanged.
      {:ok, expected_data} = OpenApiSpex.cast_value(data, data_schema, spec)

      envelope = %{
        "type" => type,
        "id" => id,
        "event_id" => data["event_id"],
        "event_version" => event_version,
        "occurred_at" => occurred_at,
        "data" => data
      }

      expected =
        struct!(variant."x-struct",
          type: type,
          id: id,
          event_id: data["event_id"],
          event_version: event_version,
          occurred_at: expected_occurred_at,
          data: expected_data
        )

      assert OpenApiSpex.cast_value(envelope, @domain_event_ref, spec) == {:ok, expected}
    end
  end

  # open_api_spex 3.22.4 reads the discriminator only on a schema typed
  # `object`, which is why the envelope declares that type: without it, it
  # tries every variant in turn and reports a vaguer oneOf failure.
  for {label, type, expected_reason} <- [
        {"an unknown type", "GuestTeleported", :invalid_discriminator_value},
        {"no type", nil, :no_value_for_discriminator}
      ] do
    test "rejects an envelope with #{label}" do
      type = unquote(type)
      expected_reason = unquote(expected_reason)

      envelope = Map.put(valid_envelope(), "type", type)

      assert {:error, [%Cast.Error{reason: ^expected_reason}]} =
               OpenApiSpex.cast_value(envelope, @domain_event_ref, ApiSpec.spec())
    end
  end

  for path <- [
        ["id"],
        ["event_id"],
        ["event_version"],
        ["occurred_at"],
        ["data"],
        ["data", "event_id"]
      ] do
    test "rejects an envelope without #{Enum.join(path, ".")}" do
      path = unquote(path)
      expected_reason = :missing_field

      {_removed, envelope} = pop_in(valid_envelope(), path)

      assert {:error, [%Cast.Error{reason: ^expected_reason}]} =
               OpenApiSpex.cast_value(envelope, @domain_event_ref, ApiSpec.spec())
    end
  end

  for {path, malformed} <- [
        {["id"], "0193a3b4-7c1e"},
        {["occurred_at"], "2026-12-05 at ten"},
        {["data", "event_id"], "0193a3b4-7c1e"}
      ] do
    test "rejects an envelope whose #{Enum.join(path, ".")} is malformed" do
      path = unquote(path)
      malformed = unquote(malformed)
      expected_reason = :invalid_format

      envelope = put_in(valid_envelope(), path, malformed)

      assert {:error, [%Cast.Error{reason: ^expected_reason}]} =
               OpenApiSpex.cast_value(envelope, @domain_event_ref, ApiSpec.spec())
    end
  end

  # Versions count the domain events recorded about an Event from 1.
  test "rejects an envelope whose event_version is below 1" do
    below_first = 0
    expected_reason = :minimum

    envelope = Map.put(valid_envelope(), "event_version", below_first)

    assert {:error, [%Cast.Error{reason: ^expected_reason}]} =
             OpenApiSpex.cast_value(envelope, @domain_event_ref, ApiSpec.spec())
  end

  # The contract is closed at both levels, so a field the server adds by
  # mistake fails its own tests instead of reaching the clients undeclared.
  for path <- [["sequence"], ["data", "title"]] do
    test "rejects an envelope with an undeclared #{Enum.join(path, ".")}" do
      path = unquote(path)
      extra_value = "unexpected"
      expected_reason = :unexpected_field

      envelope = put_in(valid_envelope(), path, extra_value)

      assert {:error, [%Cast.Error{reason: ^expected_reason}]} =
               OpenApiSpex.cast_value(envelope, @domain_event_ref, ApiSpec.spec())
    end
  end

  # The contract says exactly what each variant carries: a later domain
  # event about no Event has no event_id nor event_version at envelope
  # level, rather than ones that may be null on every variant.
  test "variant_schema/4 gives a variant about no Event no event_id and no event_version" do
    title = "ForumChannelSet"
    description = "A Discord server's forum channel was set."
    # Any payload schema stands in for the new domain event's own.
    data_module = ServerWeb.Schemas.RosterChangedData
    expected_required = [:type, :id, :occurred_at, :data]

    variant =
      DomainEvent.variant_schema(title, description, data_module, :no_event)

    assert {Map.take(variant.properties, [:event_id, :event_version]), variant.required} ==
             {%{}, expected_required}
  end

  defp properties(schema), do: Map.to_list(schema.properties || %{})

  # A valid payload for `data_schema`, as JSON decodes it: open_api_spex's
  # example of each property, which matches its type and format.
  defp sample_data(data_schema, spec),
    do: data_schema |> Schema.example(spec) |> JSON.encode!() |> JSON.decode!()

  # A RosterChanged envelope that matches the spec, for the rejection tests
  # to break one part of.
  defp valid_envelope do
    %{
      "type" => "RosterChanged",
      "id" => "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b",
      "event_id" => "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c",
      "event_version" => 2,
      "occurred_at" => "2026-12-05T10:00:00Z",
      "data" => %{"event_id" => "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"}
    }
  end
end
