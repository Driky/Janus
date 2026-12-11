defmodule Bot.Discord.Infrastructure.ServerClientFrozenEventsTest do
  # The stream's calls take its own connection, so nothing is read from
  # the application environment: async.
  use ExUnit.Case, async: true

  alias Bot.Discord.Infrastructure.ServerClient

  @frozen_events_path "/api/domain-events/consumers/bot/frozen-events"
  @held_path "/api/domain-events/consumers/bot/held"
  @api_token "test-bot-api-token-0123456789abcdef"

  setup do
    bypass = Bypass.open()

    {:ok,
     bypass: bypass,
     connection: [base_url: "http://localhost:#{bypass.port}", api_token: @api_token]}
  end

  describe "freeze_event" do
    test "asks the server to freeze the Event with a POST to the consumer's frozen Events", %{
      bypass: bypass,
      connection: connection
    } do
      position = "742-18"
      gathering_id = "0193f1a2-7b3c-7def-8123-456789abcdef"
      error = "The domain event handler Bot.Notify failed on RosterChanged: it returned :error"
      expected_body = %{"position" => position, "event_id" => gathering_id, "error" => error}
      test_process = self()

      Bypass.expect_once(bypass, "POST", @frozen_events_path, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test_process, {:asked, JSON.decode!(body)})

        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.resp(
          200,
          JSON.encode!(%{
            "consumer" => "bot",
            "event_id" => gathering_id,
            "position" => position,
            "frozen_at" => "2026-12-11T08:00:00Z"
          })
        )
      end)

      assert ServerClient.freeze_event("bot", position, gathering_id, error, connection) == :ok
      assert_received {:asked, ^expected_body}
    end
  end

  describe "hold_stream_message" do
    for {outcome, expected} <- [{"held", {:ok, :held}}, {"not_frozen", {:ok, :not_frozen}}] do
      test "asks the server to hold back the stream message and returns #{inspect(expected)} when it answers #{outcome}",
           %{bypass: bypass, connection: connection} do
        position = "742-19"
        gathering_id = "0193f1a2-7b3c-7def-8123-456789abcdef"
        expected_body = %{"position" => position, "event_id" => gathering_id}
        test_process = self()

        Bypass.expect_once(bypass, "POST", @held_path, fn conn ->
          {:ok, body, conn} = Plug.Conn.read_body(conn)
          send(test_process, {:asked, JSON.decode!(body)})

          conn
          |> Plug.Conn.put_resp_content_type("application/json")
          |> Plug.Conn.resp(
            200,
            JSON.encode!(%{
              "consumer" => "bot",
              "event_id" => gathering_id,
              "position" => position,
              "outcome" => unquote(outcome)
            })
          )
        end)

        assert ServerClient.hold_stream_message("bot", position, gathering_id, connection) ==
                 unquote(expected)

        assert_received {:asked, ^expected_body}
      end
    end
  end
end
