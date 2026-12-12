defmodule Bot.Discord.Infrastructure.ServerClientRescheduleTest do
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
  @schedule %{
    starts_at_local: "2027-07-03T19:30",
    time_zone: "Europe/Lisbon",
    duration_minutes: 240
  }
  @request %{person_id: @person_id, schedule: @schedule}

  # A scheduled event as the server answers it once rescheduled.
  @scheduled_body JSON.encode!(%{
                    "event_id" => @event_id,
                    "discord_server_id" => "1100000000000000001",
                    "status" => "scheduled",
                    "title" => "Picnic by the lake",
                    "description" => "Bring something to share.",
                    "mode" => "call_for_interest",
                    "schedule" => %{
                      "starts_at" => "2027-07-03T18:30:00Z",
                      "ends_at" => "2027-07-03T22:30:00Z",
                      "time_zone" => "Europe/Lisbon",
                      "duration_minutes" => 240,
                      "tentative" => false
                    },
                    "place" => nil,
                    "forum_post" => %{
                      "forum_channel_id" => "1578694137836732426",
                      "post_id" => "1578694137836750001"
                    },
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
                      "interested" => 2,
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

  # Only the event's organizers reschedule it, whatever their role in its
  # Discord server, so the member's Discord server and admin rights do not
  # go with it.
  test "reschedule_event posts the acting Person and the new schedule as stated, with no Discord server, and returns the event rescheduled",
       %{bypass: bypass} do
    expected_body = %{
      "acting_person_id" => @person_id,
      "schedule" => %{
        "starts_at_local" => "2027-07-03T19:30",
        "time_zone" => "Europe/Lisbon",
        "duration_minutes" => 240
      }
    }

    test_process = self()

    Bypass.expect_once(bypass, "POST", "/api/events/#{@event_id}/reschedule", fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test_process, {:sent, JSON.decode!(body)})
      respond(conn, 200, @scheduled_body)
    end)

    {:ok, event} = ServerClient.reschedule_event(@event_id, @request, @answer_timeout_ms)

    assert_received {:sent, ^expected_body}
    assert {event.status, event.schedule.starts_at} == {"scheduled", ~U[2027-07-03 18:30:00Z]}
  end

  # Each refusal the member can be told about gets its own reason: the
  # 409 says which conflict, machine readably, and the 422 which field it
  # refused, with the server's words on a refused start, which the reply
  # quotes.
  for {label, status, body, expected_reason} <- [
        {"no event the Person may see", 404, ~s({"errors":{"detail":"Not Found"}}), :not_found},
        {"a Person who does not organize the event", 403,
         ~s({"errors":{"detail":"Only the event's organizers may reschedule it."}}),
         :not_an_organizer},
        {"a draft", 409, ~s({"errors":{"detail":"A draft.","reason":"not_published"}}),
         :not_published},
        {"an event not scheduled yet", 409,
         ~s({"errors":{"detail":"Not scheduled.","reason":"not_scheduled"}}), :not_scheduled},
        {"an event that already took place", 409,
         ~s({"errors":{"detail":"It took place.","reason":"already_took_place"}}),
         :already_took_place},
        {"a cancelled event", 409,
         ~s({"errors":{"detail":"It is cancelled.","reason":"already_cancelled"}}),
         :already_cancelled},
        {"a time zone it does not know", 422,
         ~s({"errors":{"detail":"Unprocessable Entity","fields":[{"pointer":"/schedule/time_zone","message":"unknown"}]}}),
         :unknown_time_zone},
        {"a start it refuses", 422,
         ~s({"errors":{"detail":"Unprocessable Entity","fields":[{"pointer":"/schedule/starts_at_local","message":"the start is in the past"}]}}),
         {:refused_start, "the start is in the past"}},
        {"another field refused", 422,
         ~s({"errors":{"detail":"Unprocessable Entity","fields":[{"pointer":"/acting_person_id","message":"no Person has this ID"}]}}),
         :rejected},
        {"a failure on the server's side", 503, ~s({"errors":{}}), :unavailable},
        {"a conflict reason it does not know", 409,
         ~s({"errors":{"detail":"Archived.","reason":"archived"}}), :rejected}
      ] do
    test "reschedule_event gives a coarse reason and logs why when the server answers #{label}",
         %{bypass: bypass, base_url: base_url} do
      expected_reason = unquote(Macro.escape(expected_reason))

      expected_line =
        "[warning] Rescheduling event #{@event_id} for Person #{@person_id} " <>
          "at #{base_url} failed: "

      Bypass.expect_once(
        bypass,
        "POST",
        "/api/events/#{@event_id}/reschedule",
        &respond(&1, unquote(status), unquote(body))
      )

      {result, log} =
        with_log(fn -> ServerClient.reschedule_event(@event_id, @request, @answer_timeout_ms) end)

      assert {result, log =~ expected_line} == {{:error, expected_reason}, true}
    end
  end

  defp respond(conn, status, body) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.resp(status, body)
  end
end
