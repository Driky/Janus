defmodule Bot.Discord.Infrastructure.ServerClientDeclineTest do
  # Not async: the tests set the server's base URL in the application
  # environment, which the client reads.
  use ExUnit.Case, async: false

  alias Bot.Discord.Infrastructure.ServerClient

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"

  setup do
    bypass = Bypass.open()
    Application.put_env(:bot, :server_base_url, "http://localhost:#{bypass.port}")
    on_exit(fn -> Application.delete_env(:bot, :server_base_url) end)
    {:ok, bypass: bypass, base_url: "http://localhost:#{bypass.port}"}
  end

  describe "decline_participation" do
    # Can't make it is the Person's own, whatever their role in the event's
    # Discord server, so the member's Discord server does not go with it.
    test "posts the acting Person, with no Discord server, and says the server recorded it",
         %{bypass: bypass} do
      expected_body = %{"acting_person_id" => @person_id}
      test_process = self()

      Bypass.expect_once(
        bypass,
        "POST",
        "/api/events/#{@event_id}/decline-participation",
        fn conn ->
          {:ok, body, conn} = Plug.Conn.read_body(conn)
          send(test_process, {:sent, JSON.decode!(body)})
          respond(conn, 200, participation_body())
        end
      )

      result = ServerClient.decline_participation(@event_id, @person_id)

      assert_received {:sent, ^expected_body}
      assert result == :ok
    end
  end

  defp participation_body do
    JSON.encode!(%{"event_id" => @event_id, "person_id" => @person_id, "status" => "declined"})
  end

  defp respond(conn, status, body) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.resp(status, body)
  end
end
