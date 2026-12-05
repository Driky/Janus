defmodule Janus.Client.DomainEventsTest do
  use ExUnit.Case, async: true

  alias Janus.Client.Decoder
  alias Janus.Client.DomainEvent
  alias Janus.Client.DomainEvents
  alias Janus.Client.Error
  alias Janus.Client.EventCancelled
  alias Janus.Client.EventCancelledData
  alias Janus.Client.RosterChanged
  alias Janus.Client.RosterChangedData

  @id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @event_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  @occurred_at "2026-12-05T10:00:00Z"
  @decoded_occurred_at ~U[2026-12-05 10:00:00Z]

  @variants [{RosterChanged, RosterChangedData}, {EventCancelled, EventCancelledData}]

  # No operation returns a domain event yet, yet the generator writes a
  # struct for each variant and its payload, as for any response schema.
  for {variant, data} <- @variants do
    test "the generated client decodes a #{inspect(variant)} into its struct" do
      variant = unquote(variant)
      data = unquote(data)

      assert Decoder.decode(envelope(variant), {variant, :t}) ==
               {:ok, decoded_envelope(variant, data)}
    end
  end

  describe "decode/1" do
    for {variant, data} <- @variants do
      test "decodes a #{inspect(variant)} envelope into the variant its type names" do
        variant = unquote(variant)
        data = unquote(data)

        assert DomainEvents.decode(envelope(variant)) == {:ok, decoded_envelope(variant, data)}
      end
    end

    # The server deploys before the bot, so it can publish an event the bot
    # does not know yet; the bot must be able to tell that apart and skip it.
    test "reports a type the client does not know as an unknown event type" do
      unknown_type = "GuestTeleported"
      envelope = Map.put(envelope(RosterChanged), "type", unknown_type)
      expected_error = %Error{reason: :unknown_event_type, details: %{type: unknown_type}}

      assert DomainEvents.decode(envelope) == {:error, expected_error}
    end

    test "says where a known event does not match its variant's schema" do
      malformed_occurred_at = "2026-12-05 at ten"
      envelope = Map.put(envelope(RosterChanged), "occurred_at", malformed_occurred_at)
      expected_reason = :invalid_body
      expected_path = ["occurred_at"]

      assert {:error, %Error{reason: ^expected_reason, details: %{path: ^expected_path}}} =
               DomainEvents.decode(envelope)
    end

    # Unlike an unknown type, these are not events at all: the same reason
    # as any body that does not match its schema.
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
  # type is the one the generated union maps to the variant.
  defp envelope(variant) do
    %{
      "type" => type_of(variant),
      "id" => @id,
      "occurred_at" => @occurred_at,
      "data" => %{"event_id" => @event_id}
    }
  end

  defp decoded_envelope(variant, data) do
    struct!(variant,
      type: type_of(variant),
      id: @id,
      occurred_at: @decoded_occurred_at,
      data: struct!(data, event_id: @event_id)
    )
  end

  defp type_of(variant) do
    {type, ^variant} =
      Enum.find(DomainEvent.__variants__(), fn {_type, mod} -> mod == variant end)

    type
  end
end
