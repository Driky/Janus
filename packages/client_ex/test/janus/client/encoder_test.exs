defmodule Janus.Client.EncoderTest do
  use ExUnit.Case, async: true

  alias Janus.Client.Encoder
  alias Janus.Client.TestGuest
  alias Janus.Client.TestInvitation
  alias Janus.Client.TestRsvp
  alias Janus.Client.TestSetting

  # A field the schema does not require may be left out, but not sent as
  # null where its type does not allow null.
  test "leaves out an optional field that is nil" do
    rsvp = %TestRsvp{answer: "yes", comment: nil}
    expected = %{"answer" => "yes"}

    assert Encoder.encode(rsvp, {TestRsvp, :t}) == expected
  end

  # false is a value like any other, and a required field the schema lets be
  # null is sent as null: only an optional nil is left out.
  for {label, setting, expected} <- [
        {"a required field that is false", %TestSetting{enabled: false, muted: true, note: "n"},
         %{"enabled" => false, "muted" => true, "note" => "n"}},
        {"an optional field that is false", %TestSetting{enabled: true, muted: false, note: "n"},
         %{"enabled" => true, "muted" => false, "note" => "n"}},
        {"a required field that is nil, as null",
         %TestSetting{enabled: true, muted: true, note: nil},
         %{"enabled" => true, "muted" => true, "note" => nil}}
      ] do
    test "sends #{label}" do
      setting = unquote(Macro.escape(setting))
      expected = unquote(Macro.escape(expected))

      assert Encoder.encode(setting, {TestSetting, :t}) == expected
    end
  end

  # A schema that may be null, such as a call for interest's schedule, is
  # typed as a union of the schema and null: given, it is encoded as the
  # schema it is.
  test "sends a nested schema a union allows as an object" do
    invitation = %TestInvitation{guest: %TestGuest{name: "Ada"}}
    expected = %{"guest" => %{"name" => "Ada"}}

    assert Encoder.encode(invitation, {TestInvitation, :t}) == expected
  end

  # A caller may build the wrong schema for a field, such as a published
  # event's schedule in place of a draft's: the types do not stop it at
  # compile time. Sent as it is, it would fail far from the cause, or be
  # written in a shape the server never described.
  test "refuses a struct no member of its union names, naming the struct and the union" do
    invitation = %TestInvitation{guest: %TestRsvp{answer: "yes"}}

    expected_message =
      ~r/Janus\.Client\.TestRsvp.*\{:union, \[\{Janus\.Client\.TestGuest, :t\}, :null\]\}/

    assert_raise ArgumentError, expected_message, fn ->
      Encoder.encode(invitation, {TestInvitation, :t})
    end
  end

  # A struct that is no generated schema, such as the DateTime the
  # generator types a date-time field with, is a value JSON.encode! writes
  # itself: in a union that may be null, it is passed through as it is.
  test "passes a DateTime in a nullable date-time union through as it is" do
    sent_at = ~U[2027-03-14 18:30:00Z]
    union = {:union, [{:string, "date-time"}, :null]}

    assert Encoder.encode(sent_at, union) == sent_at
  end
end
