defmodule Bot.Discord.Infrastructure.ServerClientPublishTest do
  # Not async: the tests set the server's base URL in the application
  # environment, which the client reads.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Bot.Discord.Domain.DiscordMember
  alias Bot.Discord.Infrastructure.ServerClient

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"

  # An event as the server answers it once published, in its forum, with
  # its post recorded or not.
  defp event_body(post_id) do
    JSON.encode!(%{
      "event_id" => @event_id,
      "discord_server_id" => "1100000000000000001",
      "status" => "scheduled",
      "title" => "Picnic by the lake",
      "description" => "Bring something to share.",
      "schedule" => nil,
      "forum_post" => %{"forum_channel_id" => "1578694137836732426", "post_id" => post_id},
      "organizer_ids" => [@person_id],
      "organizers" => [
        %{
          "person_id" => @person_id,
          "display_name" => "Ada",
          "discord_user_id" => "80351110224678912"
        }
      ]
    })
  end

  setup do
    bypass = Bypass.open()
    Application.put_env(:bot, :server_base_url, "http://localhost:#{bypass.port}")
    on_exit(fn -> Application.delete_env(:bot, :server_base_url) end)
    {:ok, bypass: bypass, base_url: "http://localhost:#{bypass.port}"}
  end

  describe "publish_event" do
    # The member's Discord server and admin rights go with it, so a server
    # admin of the event's Discord server may publish it as organizer.
    test "posts the acting Person and the member's Discord server, and returns the event published",
         %{bypass: bypass} do
      expected_body = %{
        "acting_person_id" => @person_id,
        "server" => %{"discord_server_id" => "1100000000000000001", "administrator" => true}
      }

      test_process = self()

      Bypass.expect_once(bypass, "POST", "/api/events/#{@event_id}/publish", fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test_process, {:sent, JSON.decode!(body)})
        respond(conn, 200, event_body(nil))
      end)

      {:ok, event} = ServerClient.publish_event(@event_id, publish_request())

      assert_received {:sent, ^expected_body}
      assert {event.event_id, event.status} == {@event_id, "scheduled"}
    end
  end

  defp publish_request do
    %{
      person_id: @person_id,
      member: %DiscordMember{
        user_id: "80351110224678912",
        display_name: "Ada",
        server_id: "1100000000000000001",
        server_admin?: true
      }
    }
  end

  defp respond(conn, status, body) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.resp(status, body)
  end
end
