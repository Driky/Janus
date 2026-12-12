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

  defp respond(conn, status, body) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.resp(status, body)
  end
end
