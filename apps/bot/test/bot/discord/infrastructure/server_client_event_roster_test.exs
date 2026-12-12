defmodule Bot.Discord.Infrastructure.ServerClientEventRosterTest do
  # Not async: the tests set the server's base URL in the application
  # environment, which the client reads.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Bot.Discord.Domain.RosterParticipant
  alias Bot.Discord.Infrastructure.ServerClient

  # The time budget of a call the local server answers: long enough for it
  # to answer even on a loaded machine, as under the parallel gate, so only
  # a server that never answers reaches a timeout. It costs nothing while
  # the server answers.
  @answer_timeout_ms 30_000

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"

  setup do
    bypass = Bypass.open()
    Application.put_env(:bot, :server_base_url, "http://localhost:#{bypass.port}")
    on_exit(fn -> Application.delete_env(:bot, :server_base_url) end)
    {:ok, bypass: bypass}
  end

  # The domain event handlers act for no Person: they read who is on the
  # roster, with their Discord account, to mention those Interested.
  test "get_event_roster reads the event's roster for a reader acting for no Person", %{
    bypass: bypass
  } do
    body =
      JSON.encode!(%{
        "roster" => [
          %{
            "person_id" => "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10",
            "display_name" => "Bea",
            "discord_user_id" => "80351110224678913",
            "status" => "interested"
          },
          %{
            "person_id" => "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e11",
            "display_name" => "Cy",
            "discord_user_id" => nil,
            "status" => "going"
          }
        ]
      })

    expected_roster = [
      %RosterParticipant{
        person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10",
        display_name: "Bea",
        discord_user_id: "80351110224678913",
        status: "interested"
      },
      %RosterParticipant{
        person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e11",
        display_name: "Cy",
        discord_user_id: nil,
        status: "going"
      }
    ]

    Bypass.expect_once(bypass, "GET", "/api/events/#{@event_id}/roster", fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(200, body)
    end)

    assert ServerClient.get_event_roster(@event_id, @answer_timeout_ms) == {:ok, expected_roster}
  end

  # A draft, or an event gone: a reader acting for no Person sees none.
  test "get_event_roster says no event is found, and logs why, when the server answers 404", %{
    bypass: bypass
  } do
    Bypass.expect_once(bypass, "GET", "/api/events/#{@event_id}/roster", fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(404, ~s({"errors":{"detail":"Not Found"}}))
    end)

    {result, log} =
      with_log(fn -> ServerClient.get_event_roster(@event_id, @answer_timeout_ms) end)

    assert {result, log =~ "Reading the roster of event #{@event_id}"} ==
             {{:error, :not_found}, true}
  end
end
