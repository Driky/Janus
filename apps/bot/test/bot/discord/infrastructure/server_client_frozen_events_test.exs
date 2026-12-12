defmodule Bot.Discord.Infrastructure.ServerClientFrozenEventsTest do
  # The stream's calls take its own connection, so nothing is read from
  # the application environment: async.
  use ExUnit.Case, async: true

  alias Bot.Discord.Infrastructure.ServerClient

  @frozen_events_path "/api/domain-events/consumers/bot/frozen-events"
  @held_path "/api/domain-events/consumers/bot/held"
  @api_token "test-bot-api-token-0123456789abcdef"
  # The time budget of a call the local server answers: long enough for it
  # to answer even on a loaded machine, as under the parallel gate, so only
  # a server that never answers reaches a timeout. It costs nothing while
  # the server answers.
  @answer_timeout_ms 30_000

  setup do
    bypass = Bypass.open()

    {:ok,
     bypass: bypass,
     connection: [
       base_url: "http://localhost:#{bypass.port}",
       api_token: @api_token,
       timeout: @answer_timeout_ms
     ]}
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

  # The stream crashes on the stream message then, so it is never moved
  # past without the server having recorded it: the log says why.
  describe "a failed call" do
    test "logs an error naming the Event and the position, and returns the reason", %{
      bypass: bypass,
      connection: connection
    } do
      position = "742-20"
      # An Event ID no other test names: the tests run async, and another
      # test's log capture takes every process's lines.
      gathering_id = "0193f1a2-7b3c-7def-8123-0000000045ff"
      expected_reason = {:error_response, 503}

      expected_line =
        "[error] Freezing Event #{gathering_id} for consumer bot at position #{position} at " <>
          "#{connection[:base_url]} failed: it answered with status 503"

      Bypass.expect_once(bypass, "POST", @frozen_events_path, fn conn ->
        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.resp(503, ~s({"errors":{"detail":"away"}}))
      end)

      {result, log} =
        ExUnit.CaptureLog.with_log(fn ->
          ServerClient.freeze_event("bot", position, gathering_id, "boom", connection)
        end)

      assert {result, log =~ expected_line} == {{:error, expected_reason}, true}
    end

    # The stream gives each call the timeout its connection carries, so a
    # test whose server answers can wait long on a loaded machine and one
    # whose server never answers short.
    test "gives up after the timeout the connection carries", %{
      bypass: bypass,
      connection: connection
    } do
      no_answer_timeout_ms = 200
      position = "742-21"
      # An Event ID no other test names, as above.
      gathering_id = "0193f1a2-7b3c-7def-8123-0000000046ff"

      expected_line =
        "[error] Freezing Event #{gathering_id} for consumer bot at position #{position} at " <>
          "#{connection[:base_url]} failed: it did not answer within #{no_answer_timeout_ms} ms"

      never_answer(bypass, "POST", @frozen_events_path)

      {result, log} =
        ExUnit.CaptureLog.with_log(fn ->
          ServerClient.freeze_event(
            "bot",
            position,
            gathering_id,
            "boom",
            Keyword.put(connection, :timeout, no_answer_timeout_ms)
          )
        end)

      assert {result, log =~ expected_line} == {{:error, :timeout}, true}
    end
  end

  # A server that holds the request until the test ends, so only the
  # timeout ends the call.
  defp never_answer(bypass, method, path) do
    test_pid = self()

    Bypass.pass(bypass)

    Bypass.stub(bypass, method, path, fn conn ->
      test_ref = Process.monitor(test_pid)

      receive do
        {:DOWN, ^test_ref, :process, ^test_pid, _reason} -> conn
      end
    end)
  end
end
