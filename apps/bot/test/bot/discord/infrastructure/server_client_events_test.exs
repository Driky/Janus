defmodule Bot.Discord.Infrastructure.ServerClientEventsTest do
  # Not async: the tests set the server's base URL in the application
  # environment, which the client reads.
  use ExUnit.Case, async: false

  alias Bot.Discord.Domain.DiscordMember
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Infrastructure.ServerClient

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"

  # An event as the server answers it: a draft starting at 19:30 in Paris
  # (UTC+1 in March), for two and a half hours.
  @event_body JSON.encode!(%{
                "event_id" => @event_id,
                "discord_server_id" => "1100000000000000001",
                "status" => "draft",
                "title" => "Picnic by the lake",
                "description" => "Bring something to share.",
                "schedule" => %{
                  "starts_at" => "2027-03-14T18:30:00Z",
                  "ends_at" => "2027-03-14T21:00:00Z",
                  "time_zone" => "Europe/Paris",
                  "duration_minutes" => 150
                },
                "organizer_ids" => [@person_id]
              })

  @expected_event %Event{
    event_id: @event_id,
    title: "Picnic by the lake",
    description: "Bring something to share.",
    status: "draft",
    schedule: %EventSchedule{
      starts_at: ~U[2027-03-14 18:30:00Z],
      ends_at: ~U[2027-03-14 21:00:00Z],
      time_zone: "Europe/Paris",
      duration_minutes: 150
    }
  }

  setup do
    bypass = Bypass.open()
    Application.put_env(:bot, :server_base_url, "http://localhost:#{bypass.port}")
    on_exit(fn -> Application.delete_env(:bot, :server_base_url) end)
    {:ok, bypass: bypass, base_url: "http://localhost:#{bypass.port}"}
  end

  describe "draft_event" do
    test "posts the draft for the acting Person and returns the event the server drafted", %{
      bypass: bypass
    } do
      expected_body = %{
        "acting_person_id" => @person_id,
        "server" => %{"discord_server_id" => "1100000000000000001", "administrator" => false},
        "title" => "Picnic by the lake",
        "description" => "Bring something to share.",
        "schedule" => %{
          "starts_at_local" => "2027-03-14T19:30",
          "time_zone" => "Europe/Paris",
          "duration_minutes" => 150
        },
        "idempotency_key" => "discord-interaction:1300000000000000020"
      }

      test_process = self()

      Bypass.expect_once(bypass, "POST", "/api/events", fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test_process, {:sent, JSON.decode!(body)})
        respond(conn, 201, @event_body)
      end)

      result = ServerClient.draft_event(draft_request())

      assert_received {:sent, ^expected_body}
      assert result == {:ok, @expected_event}
    end
  end

  defp draft_request do
    %{
      person_id: @person_id,
      member: %DiscordMember{
        user_id: "80351110224678912",
        display_name: "Ada",
        server_id: "1100000000000000001",
        server_admin?: false
      },
      idempotency_key: "discord-interaction:1300000000000000020",
      draft: %{
        title: "Picnic by the lake",
        description: "Bring something to share.",
        starts_at_local: "2027-03-14T19:30",
        duration_minutes: 150,
        time_zone: "Europe/Paris"
      }
    }
  end

  defp respond(conn, status, body) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.resp(status, body)
  end
end
