defmodule Janus.Client.DomainEventsTest do
  use ExUnit.Case, async: true

  alias Janus.Client.DomainEvent
  alias Janus.Client.DomainEvents
  alias Janus.Client.Error
  alias Janus.Client.RosterChanged

  @id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @event_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  @event_version 2
  @occurred_at "2026-12-05T10:00:00Z"
  @decoded_occurred_at ~U[2026-12-05 10:00:00Z]

  describe "decode/1" do
    # The variants come from the generated union, so a new domain event gets
    # this test with no edit here, its `data` built from its payload's
    # fields.
    for {type, variant} <- DomainEvent.__variants__() do
      test "decodes a #{type} envelope into the variant its type names" do
        variant = unquote(variant)

        assert DomainEvents.decode(envelope(variant)) == {:ok, decoded_envelope(variant)}
      end
    end

    # The server deploys before the bot, so it can publish a domain event the
    # bot does not know yet; the bot must be able to tell that apart and skip
    # it.
    test "reports a type the client does not know as an unknown domain event type" do
      unknown_type = "GuestTeleported"
      envelope = Map.put(envelope(RosterChanged), "type", unknown_type)
      expected_error = %Error{reason: :unknown_event_type, details: %{type: unknown_type}}

      assert DomainEvents.decode(envelope) == {:error, expected_error}
    end

    test "says where a known domain event does not match its variant's schema" do
      malformed_occurred_at = "2026-12-05 at ten"
      envelope = Map.put(envelope(RosterChanged), "occurred_at", malformed_occurred_at)
      expected_reason = :invalid_body
      expected_path = ["occurred_at"]

      assert {:error, %Error{reason: ^expected_reason, details: %{path: ^expected_path}}} =
               DomainEvents.decode(envelope)
    end

    # Unlike an unknown type, these are not domain events at all: the same
    # reason as any body that does not match its schema.
    for {label, envelope} <- [
          {"has no type", %{"id" => @id}},
          {"has a type that is not a string", %{"type" => 1}},
          {"is a list", [%{"type" => "RosterChanged"}]},
          {"is null", nil}
        ] do
      test "rejects an envelope that #{label} as an invalid body" do
        envelope = unquote(Macro.escape(envelope))
        expected_reason = :invalid_body

        assert {:error, %Error{reason: ^expected_reason}} = DomainEvents.decode(envelope)
      end
    end
  end

  # The envelope of `variant` as the server sends it, decoded from JSON. Its
  # type is the one the generated union maps to the variant, its `data` a
  # valid payload built from the payload's fields.
  # A variant about an Event names it at envelope level too, as its data
  # does, with its Event version; one about no Event has neither.
  defp envelope(variant) do
    {data, _decoded} = payload_sample(variant)

    Map.merge(
      %{
        "type" => type_of(variant),
        "id" => @id,
        "occurred_at" => @occurred_at,
        "data" => data
      },
      Map.new(about_event(variant, data["event_id"]), fn {field, value} ->
        {Atom.to_string(field), value}
      end)
    )
  end

  defp decoded_envelope(variant) do
    {data, decoded} = payload_sample(variant)

    struct!(
      variant,
      [type: type_of(variant), id: @id, occurred_at: @decoded_occurred_at, data: decoded] ++
        about_event(variant, data["event_id"])
    )
  end

  defp about_event(variant, event_id) do
    about = [event_id: event_id, event_version: @event_version]

    for {field, _type} <- variant.__fields__(:t),
        Keyword.has_key?(about, field),
        do: {field, about[field]}
  end

  defp type_of(variant) do
    {type, ^variant} =
      Enum.find(DomainEvent.__variants__(), fn {_type, mod} -> mod == variant end)

    type
  end

  defp payload_sample(variant) do
    {payload, :t} = Keyword.fetch!(variant.__fields__(:t), :data)
    sample({payload, :t})
  end

  # A valid value of the generated field type `type`: as JSON decodes it,
  # and as Janus.Client.Decoder returns it. A type no clause matches fails
  # the test that needs it: add its clause here.
  defp sample({module, :t}) when is_atom(module) do
    samples = for {field, type} <- module.__fields__(:t), do: {field, sample(type)}
    wire = Map.new(samples, fn {field, {value, _decoded}} -> {Atom.to_string(field), value} end)
    decoded = struct!(module, for({field, {_value, decoded}} <- samples, do: {field, decoded}))
    {wire, decoded}
  end

  defp sample([element_type]) do
    {value, decoded} = sample(element_type)
    {[value], [decoded]}
  end

  # A nullable field, such as PlaceSet's place: a value of its first type.
  defp sample({:union, [type | _others]}), do: sample(type)

  defp sample({:const, value}), do: {value, value}
  defp sample({:enum, [value | _others]}), do: {value, value}
  defp sample({:string, "date-time"}), do: {@occurred_at, @decoded_occurred_at}
  defp sample({:string, "date"}), do: {"2026-12-05", ~D[2026-12-05]}
  defp sample({:string, "time"}), do: {"10:00:00", ~T[10:00:00]}
  defp sample({:string, "uuid"}), do: {@event_id, @event_id}
  defp sample(:string), do: {"text", "text"}
  defp sample(:integer), do: {1, 1}
  defp sample(:number), do: {1.5, 1.5}
  defp sample(:boolean), do: {true, true}
end
