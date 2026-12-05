defmodule Janus.Client.EncoderTest do
  use ExUnit.Case, async: true

  alias Janus.Client.Encoder
  alias Janus.Client.TestRsvp

  # A field the schema does not require may be left out, but not sent as
  # null where its type does not allow null.
  test "leaves out an optional field that is nil" do
    rsvp = %TestRsvp{answer: "yes", comment: nil}
    expected = %{"answer" => "yes"}

    assert Encoder.encode(rsvp, {TestRsvp, :t}) == expected
  end
end
