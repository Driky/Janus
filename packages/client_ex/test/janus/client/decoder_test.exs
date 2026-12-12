defmodule Janus.Client.DecoderTest do
  use ExUnit.Case, async: true

  alias Janus.Client.Decoder
  alias Janus.Client.Error
  alias Janus.Client.PingResponse
  alias Janus.Client.TestEvent
  alias Janus.Client.TestGuest
  alias Janus.Client.TestRsvp
  alias Janus.Client.TestTicket

  @ping_response_type {PingResponse, :t}

  describe "a constant" do
    for {label, body} <- [
          {"holds another value", %{"message" => "ping"}},
          {"is null", %{"message" => nil}},
          {"is missing", %{}},
          {"holds another type", %{"message" => 1}}
        ] do
      test "is rejected when it #{label}" do
        body = unquote(Macro.escape(body))
        expected_reason = :invalid_body

        assert {:error, %Error{reason: ^expected_reason}} =
                 Decoder.decode(body, @ping_response_type)
      end
    end
  end

  describe "a schema" do
    test "decodes a schema nested in it, here in a list" do
      body = %{"title" => "Picnic", "guests" => [%{"name" => "Ada"}, %{"name" => "Alan"}]}

      expected_event = %TestEvent{
        title: "Picnic",
        guests: [%TestGuest{name: "Ada"}, %TestGuest{name: "Alan"}]
      }

      assert Decoder.decode(body, {TestEvent, :t}) == {:ok, expected_event}
    end

    test "says where in the body a nested value does not match" do
      body = %{"title" => "Picnic", "guests" => [%{"name" => "Ada"}, %{"name" => 4}]}
      expected_details = %{path: ["guests", 1, "name"], expected: :string, got: 4}

      assert {:error, %Error{details: ^expected_details}} =
               Decoder.decode(body, {TestEvent, :t})
    end

    test "leaves an optional field that is absent as nil" do
      body = %{"answer" => "yes"}
      expected_rsvp = %TestRsvp{answer: "yes", comment: nil}

      assert Decoder.decode(body, {TestRsvp, :t}) == {:ok, expected_rsvp}
    end

    # A required field is read as null when it is absent, so one whose type
    # allows null may be left out: a body from a server older than the field
    # still decodes, the field nil.
    test "reads a required field whose type allows null as nil when it is absent" do
      body = %{"seat" => "B12"}
      expected_ticket = %TestTicket{seat: "B12", holder: nil}

      assert Decoder.decode(body, {TestTicket, :t}) == {:ok, expected_ticket}
    end

    test "rejects a body that leaves out a required field whose type does not allow null" do
      body = %{"holder" => "Ada"}
      expected_details = %{path: ["seat"], expected: :string, got: nil}

      assert {:error, %Error{reason: :invalid_body, details: ^expected_details}} =
               Decoder.decode(body, {TestTicket, :t})
    end

    # Optional is not nullable: the field may be left out, but a value it
    # holds must match its type.
    test "rejects null in an optional field whose type does not allow it" do
      body = %{"answer" => "yes", "comment" => nil}
      expected_details = %{path: ["comment"], expected: :string, got: nil}

      assert {:error, %Error{details: ^expected_details}} =
               Decoder.decode(body, {TestRsvp, :t})
    end

    # The server deploys before the bot, so a field it adds reaches bots that
    # do not know it yet.
    test "ignores a field it does not declare" do
      body = %{"message" => "pong", "served_at" => "2026-12-05T10:00:00Z"}
      expected_response = %PingResponse{message: "pong"}

      assert Decoder.decode(body, @ping_response_type) == {:ok, expected_response}
    end

    for {label, body} <- [
          {"a string", "pong"},
          {"a list", [%{"message" => "pong"}]},
          {"null", nil}
        ] do
      test "is rejected when the body is #{label} instead of an object" do
        body = unquote(Macro.escape(body))
        expected_reason = :invalid_body

        assert {:error, %Error{reason: ^expected_reason}} =
                 Decoder.decode(body, @ping_response_type)
      end
    end
  end

  describe "a primitive" do
    for {type, value} <- [
          {:string, "pong"},
          {{:string, "uuid"}, "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"},
          {:integer, 42},
          {{:integer, "int64"}, 42},
          {:number, 4.2},
          {:number, 42},
          {{:number, "double"}, 4.2},
          {:boolean, false},
          {{:boolean, "flag"}, true},
          {:null, nil}
        ] do
      test "decodes #{inspect(value)} as itself for #{inspect(type)}" do
        type = unquote(Macro.escape(type))
        value = unquote(Macro.escape(value))

        assert Decoder.decode(value, type) == {:ok, value}
      end
    end

    for {type, value} <- [
          {:string, 1},
          {:string, nil},
          {{:string, "uuid"}, 1},
          {:integer, 4.2},
          {:integer, "42"},
          {{:integer, "int64"}, 4.2},
          {:number, "4.2"},
          {{:number, "double"}, nil},
          {:boolean, "true"},
          {{:boolean, "flag"}, 1},
          {:null, 0},
          {:null, false}
        ] do
      test "rejects #{inspect(value)} for #{inspect(type)}" do
        type = unquote(Macro.escape(type))
        value = unquote(Macro.escape(value))
        expected_reason = :invalid_body

        assert {:error, %Error{reason: ^expected_reason}} = Decoder.decode(value, type)
      end
    end
  end

  # The spec makes an Event's schedule nullable and required: null while
  # the event has no start yet. The generated Event must take both.
  describe "a nullable field of a generated schema" do
    for {label, schedule, expected_schedule} <- [
          {"null", nil, nil},
          {"a schedule",
           %{
             "starts_at" => "2027-06-12T16:00:00Z",
             "ends_at" => "2027-06-12T19:00:00Z",
             "time_zone" => "Europe/Paris",
             "duration_minutes" => 180,
             "tentative" => true
           },
           %Janus.Client.EventSchedule{
             starts_at: ~U[2027-06-12 16:00:00Z],
             ends_at: ~U[2027-06-12 19:00:00Z],
             time_zone: "Europe/Paris",
             duration_minutes: 180,
             tentative: true
           }}
        ] do
      test "decodes an Event whose schedule is #{label}" do
        body = %{
          "event_id" => "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c",
          "discord_server_id" => "1100000000000000001",
          "status" => "gauging_interest",
          "title" => "Picnic by the lake",
          "description" => "",
          "mode" => "call_for_interest",
          "schedule" => unquote(Macro.escape(schedule)),
          "schedule_event_version" => nil,
          "forum_post" => nil,
          "organizer_ids" => ["0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"],
          "organizers" => [
            %{
              "person_id" => "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b",
              "display_name" => "Ada",
              "discord_user_id" => nil
            }
          ],
          "participation_counts" => %{"interested" => 0, "going" => 0, "declined" => 0},
          "frozen" => false
        }

        expected_event = %Janus.Client.Event{
          event_id: "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c",
          discord_server_id: "1100000000000000001",
          status: "gauging_interest",
          title: "Picnic by the lake",
          description: "",
          mode: "call_for_interest",
          schedule: unquote(Macro.escape(expected_schedule)),
          schedule_event_version: nil,
          forum_post: nil,
          organizer_ids: ["0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"],
          organizers: [
            %Janus.Client.EventOrganizer{
              person_id: "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b",
              display_name: "Ada",
              discord_user_id: nil
            }
          ],
          participation_counts: %Janus.Client.EventParticipationCounts{
            interested: 0,
            going: 0,
            declined: 0
          },
          frozen: false
        }

        assert Decoder.decode(body, {Janus.Client.Event, :t}) == {:ok, expected_event}
      end
    end
  end

  # The generated typespecs declare these formats as Date, DateTime and Time.
  describe "a date or time string" do
    for {format, value, expected} <- [
          {"date-time", "2026-12-05T10:30:00Z", ~U[2026-12-05 10:30:00Z]},
          {"date", "2026-12-05", ~D[2026-12-05]},
          {"time", "10:30:00", ~T[10:30:00]}
        ] do
      test "decodes a #{format} string into its Elixir struct" do
        type = {:string, unquote(format)}
        value = unquote(value)
        expected = unquote(Macro.escape(expected))

        assert Decoder.decode(value, type) == {:ok, expected}
      end
    end

    for {format, value} <- [
          {"date-time", "2026-12-05"},
          {"date-time", "2026-12-05T10:30:00"},
          {"date", "5 December 2026"},
          {"time", "10h30"}
        ] do
      test "rejects #{inspect(value)} as a #{format} string" do
        type = {:string, unquote(format)}
        value = unquote(value)
        expected_reason = :invalid_body

        assert {:error, %Error{reason: ^expected_reason}} = Decoder.decode(value, type)
      end
    end
  end

  describe "a list" do
    test "decodes each element into the element type" do
      type = [{:string, "date"}]
      value = ["2026-12-05", "2026-12-06"]
      expected = [~D[2026-12-05], ~D[2026-12-06]]

      assert Decoder.decode(value, type) == {:ok, expected}
    end

    for {label, value} <- [
          {"the value is not a list", "2026-12-05"},
          {"an element does not match the element type", ["2026-12-05", 20_261_206]}
        ] do
      test "is rejected when #{label}" do
        type = [{:string, "date"}]
        value = unquote(Macro.escape(value))
        expected_reason = :invalid_body

        assert {:error, %Error{reason: ^expected_reason}} = Decoder.decode(value, type)
      end
    end
  end

  describe "an enum" do
    test "decodes one of its values as itself" do
      type = {:enum, ["draft", "open"]}
      value = "open"

      assert Decoder.decode(value, type) == {:ok, value}
    end

    test "rejects a value it does not list" do
      type = {:enum, ["draft", "open"]}
      value = "closed"
      expected_reason = :invalid_body

      assert {:error, %Error{reason: ^expected_reason}} = Decoder.decode(value, type)
    end
  end

  describe "a union" do
    for {value, expected} <- [{"2026-12-05", ~D[2026-12-05]}, {nil, nil}] do
      test "decodes #{inspect(value)} with the type among its types that matches" do
        type = {:union, [{:string, "date"}, :null]}
        value = unquote(value)
        expected = unquote(Macro.escape(expected))

        assert Decoder.decode(value, type) == {:ok, expected}
      end
    end

    test "rejects a value none of its types matches" do
      type = {:union, [{:string, "date"}, :null]}
      value = 20_261_205
      expected_reason = :invalid_body

      assert {:error, %Error{reason: ^expected_reason}} = Decoder.decode(value, type)
    end
  end

  # The generator falls back to these when a schema it does not render is
  # referenced, or when a schema says nothing about its type.
  describe "an untyped value" do
    for {type, value} <- [
          {:map, %{"guests" => 4}},
          {:any, ["pong", 4]},
          {:unknown, nil}
        ] do
      test "decodes #{inspect(value)} as itself for #{inspect(type)}" do
        type = unquote(type)
        value = unquote(Macro.escape(value))

        assert Decoder.decode(value, type) == {:ok, value}
      end
    end

    test "rejects a value that is not an object for :map" do
      type = :map
      value = ["guests", 4]
      expected_reason = :invalid_body

      assert {:error, %Error{reason: ^expected_reason}} = Decoder.decode(value, type)
    end
  end

  # A newer oapi_generator may write a type form this decoder does not know.
  describe "an unsupported type" do
    test "is reported as unsupported instead of decoded" do
      type = {:tuple, [:string, :integer]}
      value = ["pong", 4]
      expected_reason = :unsupported_type

      assert {:error, %Error{reason: ^expected_reason}} = Decoder.decode(value, type)
    end

    # A `{module, type}` pair names a schema only when the module has the
    # `__fields__/1` the generator writes: another tuple of two atoms, which a
    # newer generator could write, is a form this decoder does not know.
    for {label, type, value} <- [
          {"a module without __fields__/1, given an object", {URI, :t}, %{"host" => "janus"}},
          {"a module without __fields__/1, given a string", {URI, :t}, "janus"},
          {"a module that does not exist", {Janus.Client.NoSuchSchema, :t}, %{"name" => "Ada"}}
        ] do
      test "is reported as unsupported for #{label}" do
        type = unquote(Macro.escape(type))
        value = unquote(Macro.escape(value))
        expected_reason = :unsupported_type

        assert {:error, %Error{reason: ^expected_reason}} = Decoder.decode(value, type)
      end
    end

    # Otherwise a value of the unknown form would read as a server error.
    test "in a union no other type matches is reported as unsupported" do
      type = {:union, [{:tuple, [:string, :integer]}, :null]}
      value = ["pong", 4]
      expected_reason = :unsupported_type

      assert {:error, %Error{reason: ^expected_reason}} = Decoder.decode(value, type)
    end
  end
end
