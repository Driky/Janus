defmodule Bot.Discord.Infrastructure.ServerClientSetPlaceTest do
  # Not async: the tests set the server's base URL in the application
  # environment, which the client reads.
  use ExUnit.Case, async: false

  alias Bot.Discord.Infrastructure.ServerClient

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
                     "participation_counts" => %{"interested" => 0}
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

      {:ok, event} = ServerClient.set_place(@event_id, %{person_id: @person_id, place: @place})

      assert_received {:sent, ^expected_body}
      assert {event.event_id, event.place} == {@event_id, @place}
    end
  end

  defp respond(conn, status, body) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.resp(status, body)
  end
end
