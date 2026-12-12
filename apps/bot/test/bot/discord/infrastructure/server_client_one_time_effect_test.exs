defmodule Bot.Discord.Infrastructure.ServerClientOneTimeEffectTest do
  # Not async: the tests set the server's base URL in the application
  # environment, which the client reads.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Bot.Discord.Infrastructure.ServerClient

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @event_version 7
  @claimant "5b0f2d43-7c55-4a8e-9f5e-0c1d2e3f4a5b"
  @lease_ms 25_000
  # The bot's stream reads under the consumer bot (config/config.exs), so
  # its effects are claimed under that consumer.
  @claims_path "/api/domain-events/consumers/bot/one-time-effects/claims"
  @completions_path "/api/domain-events/consumers/bot/one-time-effects/completions"
  # The time budget of a call the local server answers: long enough for it
  # to answer even on a loaded machine, as under the parallel gate, so only
  # a server that never answers reaches a timeout. It costs nothing while
  # the server answers.
  @answer_timeout_ms 30_000

  setup do
    bypass = Bypass.open()
    Application.put_env(:bot, :server_base_url, "http://localhost:#{bypass.port}")
    on_exit(fn -> Application.delete_env(:bot, :server_base_url) end)
    {:ok, bypass: bypass}
  end

  for {answer, claim} <- [
        {"first", :first},
        {"resumed", :resumed},
        {"held", :held},
        {"completed", :completed}
      ] do
    test "claims the effect for the run under the bot's consumer, reading the server's #{answer}",
         %{bypass: bypass} do
      test_process = self()

      expected_body = %{
        "effect" => "confirm_request",
        "event_id" => @event_id,
        "event_version" => @event_version,
        "claimant" => @claimant,
        "lease_seconds" => div(@lease_ms, 1000)
      }

      Bypass.expect_once(bypass, "POST", @claims_path, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test_process, {:claimed, JSON.decode!(body)})

        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.resp(200, JSON.encode!(%{"claim" => unquote(answer)}))
      end)

      assert ServerClient.claim_one_time_effect(
               effect(),
               @claimant,
               @lease_ms,
               @answer_timeout_ms
             ) ==
               {:ok, unquote(claim)}

      assert_received {:claimed, ^expected_body}
    end
  end

  # A run that resumes looks for what was done from the first claim on,
  # the earliest any of the effect can have been done.
  test "reads the server's resumed with when the effect was first claimed", %{bypass: bypass} do
    first_claimed_at = ~U[2026-12-10 08:00:00.000000Z]

    Bypass.expect_once(bypass, "POST", @claims_path, fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(
        200,
        JSON.encode!(%{"claim" => "resumed", "first_claimed_at" => "2026-12-10T08:00:00.000000Z"})
      )
    end)

    assert ServerClient.claim_one_time_effect(effect(), @claimant, @lease_ms, @answer_timeout_ms) ==
             {:ok, {:resumed, first_claimed_at}}
  end

  # The run cannot tell whether it may ask: it fails, and the caller
  # retries a failure that may pass. The log says why, naming the
  # effect, never a member.
  for {status, reason} <- [{503, :unavailable}, {422, :rejected}] do
    test "logs a warning naming the effect and returns #{reason} when the server answers #{status}",
         %{bypass: bypass} do
      expected_start =
        "[warning] Claiming the one-time effect confirm_request of Event #{@event_id} at " <>
          "Event version #{@event_version} at "

      Bypass.expect_once(bypass, "POST", @claims_path, fn conn ->
        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.resp(unquote(status), JSON.encode!(%{"errors" => %{"detail" => "Nope"}}))
      end)

      {result, log} =
        with_log(fn ->
          ServerClient.claim_one_time_effect(effect(), @claimant, @lease_ms, @answer_timeout_ms)
        end)

      assert {result, log =~ expected_start} == {{:error, unquote(reason)}, true}
    end
  end

  test "completes the effect under the bot's consumer", %{bypass: bypass} do
    test_process = self()

    expected_body = %{
      "effect" => "confirm_request",
      "event_id" => @event_id,
      "event_version" => @event_version
    }

    Bypass.expect_once(bypass, "POST", @completions_path, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test_process, {:completed, JSON.decode!(body)})
      Plug.Conn.resp(conn, 204, "")
    end)

    assert ServerClient.complete_one_time_effect(effect(), @answer_timeout_ms) == :ok
    assert_received {:completed, ^expected_body}
  end

  # The run did the effect whole but could not record it: it fails, and
  # the caller retries. The log says why, naming the effect.
  test "logs a warning naming the effect and returns unavailable when its completion fails",
       %{bypass: bypass} do
    expected_start =
      "[warning] Completing the one-time effect confirm_request of Event #{@event_id} at " <>
        "Event version #{@event_version} at "

    Bypass.expect_once(bypass, "POST", @completions_path, fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(503, JSON.encode!(%{"errors" => %{"detail" => "Service Unavailable"}}))
    end)

    {result, log} =
      with_log(fn -> ServerClient.complete_one_time_effect(effect(), @answer_timeout_ms) end)

    assert {result, log =~ expected_start} == {{:error, :unavailable}, true}
  end

  defp effect,
    do: %{effect: "confirm_request", event_id: @event_id, event_version: @event_version}
end
