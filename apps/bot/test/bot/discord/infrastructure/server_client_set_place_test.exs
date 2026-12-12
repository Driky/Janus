defmodule Bot.Discord.Infrastructure.ServerClientSetPlaceTest do
  # Not async: the tests set the server's base URL in the application
  # environment, which the client reads.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Bot.Discord.Infrastructure.ServerClient

  # The time budget of a call the local server answers: long enough for it
  # to answer even on a loaded machine, as under the parallel gate, so only
  # a server that never answers reaches a timeout. It costs nothing while
  # the server answers.
  @answer_timeout_ms 30_000

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @place "The lakeside pavilion"

  # A draft as the server answers it once its place is set.
  @with_place_body JSON.encode!(%{
                     "event_id" => @event_id,
                     "discord_server_id" => "1100000000000000001",
                     "status" => "draft",
                     "title" => "Picnic by the lake",
                     "description" => "Bring something to share.",
                     "mode" => "call_for_interest",
                     "schedule" => nil,
                     "place" => @place,
                     "forum_post" => nil,
                     "organizer_ids" => [@person_id],
                     "organizers" => [
                       %{
                         "person_id" => @person_id,
                         "display_name" => "Ada",
                         "discord_user_id" => "80351110224678912"
                       }
                     ],
                     "participation_counts" => %{
                       "going" => 0,
                       "interested" => 0,
                       "declined" => 0
                     },
                     "frozen" => false
                   })

  setup do
    bypass = Bypass.open()
    Application.put_env(:bot, :server_base_url, "http://localhost:#{bypass.port}")
    on_exit(fn -> Application.delete_env(:bot, :server_base_url) end)
    {:ok, bypass: bypass, base_url: "http://localhost:#{bypass.port}"}
  end

  describe "set_place" do
    # Only the event's organizers set its place, whatever their role in
    # its Discord server, so the member's Discord server and admin rights
    # do not go with it.
    test "puts the acting Person and the place, with no Discord server, and returns the event with its place",
         %{bypass: bypass} do
      expected_body = %{"acting_person_id" => @person_id, "place" => @place}
      test_process = self()

      Bypass.expect_once(bypass, "PUT", "/api/events/#{@event_id}/place", fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test_process, {:sent, JSON.decode!(body)})
        respond(conn, 200, @with_place_body)
      end)

      {:ok, event} =
        ServerClient.set_place(
          @event_id,
          %{person_id: @person_id, place: @place},
          @answer_timeout_ms
        )

      assert_received {:sent, ^expected_body}
      assert {event.event_id, event.place} == {@event_id, @place}
    end

    # A Set place form left empty clears the place: the place must go as
    # JSON null, which the server takes as none, never left out, which the
    # server refuses, since the spec requires it.
    test "puts a null place for no place, so the server clears it", %{bypass: bypass} do
      expected_body = %{"acting_person_id" => @person_id, "place" => nil}
      cleared_body = @with_place_body |> JSON.decode!() |> Map.put("place", nil) |> JSON.encode!()
      test_process = self()

      Bypass.expect_once(bypass, "PUT", "/api/events/#{@event_id}/place", fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test_process, {:sent, JSON.decode!(body)})
        respond(conn, 200, cleared_body)
      end)

      {:ok, event} =
        ServerClient.set_place(
          @event_id,
          %{person_id: @person_id, place: nil},
          @answer_timeout_ms
        )

      assert_received {:sent, ^expected_body}
      assert event.place == nil
    end
  end

  # The warning names the event and the Person, never the place the
  # request carried, which the member typed: none of these answers holds
  # it, so the place never reaches the log on a refusal.
  describe "set_place gives a coarse reason and logs why the server did not set the place, never the place it sent" do
    for {label, status, body, expected_reason} <- [
          {"no event the Person may see", 404, ~s({"errors":{"detail":"Not Found"}}), :not_found},
          {"a Person who does not organize the event", 403,
           ~s({"errors":{"detail":"Only the event's organizers may set its place."}}),
           :not_an_organizer},
          {"an event that already took place", 409,
           ~s({"errors":{"detail":"It took place.","reason":"already_took_place"}}),
           :already_took_place},
          {"a cancelled event", 409,
           ~s({"errors":{"detail":"It is cancelled.","reason":"already_cancelled"}}),
           :already_cancelled},
          {"a place too long", 422,
           ~s({"errors":{"detail":"Unprocessable Entity","fields":[{"pointer":"/place","message":"a place has at most 1024 characters"}]}}),
           :place_too_long},
          {"another field refused", 422,
           ~s({"errors":{"detail":"Unprocessable Entity","fields":[{"pointer":"/acting_person_id","message":"no Person has this ID"}]}}),
           :rejected},
          {"a failure on the server's side", 503, ~s({"errors":{}}), :unavailable},
          {"a limit on the bot's rate", 429, ~s({"errors":{}}), :unavailable},
          {"a refused API token", 401, ~s({"errors":{"detail":"Unauthorized"}}), :rejected},
          {"a conflict it does not describe", 409, ~s({"errors":{"detail":"Conflict"}}),
           :rejected},
          # A reason a newer server adds is outside the enum the client
          # decodes, so the body is kept raw, as for any refusal.
          {"a conflict reason it does not know", 409,
           ~s({"errors":{"detail":"Archived.","reason":"archived"}}), :rejected}
        ] do
      test "when the server answers #{label}", %{bypass: bypass, base_url: base_url} do
        expected_reason = unquote(expected_reason)

        expected_line =
          "[warning] Setting the place of event #{@event_id} for Person #{@person_id} " <>
            "at #{base_url} failed: "

        Bypass.expect_once(
          bypass,
          "PUT",
          "/api/events/#{@event_id}/place",
          &respond(&1, unquote(status), unquote(body))
        )

        {result, log} =
          with_log(fn ->
            ServerClient.set_place(
              @event_id,
              %{person_id: @person_id, place: @place},
              @answer_timeout_ms
            )
          end)

        assert {result, log =~ expected_line, log =~ @place} ==
                 {{:error, expected_reason}, true, false}
      end
    end

    test "when the server cannot be reached", %{bypass: bypass} do
      Bypass.down(bypass)

      {result, log} =
        with_log(fn ->
          ServerClient.set_place(
            @event_id,
            %{person_id: @person_id, place: @place},
            @answer_timeout_ms
          )
        end)

      assert {result, log =~ @place} == {{:error, :unavailable}, false}
    end
  end

  defp respond(conn, status, body) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.resp(status, body)
  end
end
