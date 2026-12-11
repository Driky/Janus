defmodule Bot.Discord.Infrastructure.ServerClientOneTimeEffectTest do
  # Not async: the tests set the server's base URL in the application
  # environment, which the client reads.
  use ExUnit.Case, async: false

  alias Bot.Discord.Infrastructure.ServerClient

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @event_version 7
  @claimant "5b0f2d43-7c55-4a8e-9f5e-0c1d2e3f4a5b"
  @lease_ms 25_000
  # The bot's stream reads under the consumer bot (config/config.exs), so
  # its effects are claimed under that consumer.
  @claims_path "/api/domain-events/consumers/bot/one-time-effects/claims"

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

      assert ServerClient.claim_one_time_effect(effect(), @claimant, @lease_ms) ==
               {:ok, unquote(claim)}

      assert_received {:claimed, ^expected_body}
    end
  end

  defp effect,
    do: %{effect: "confirm_request", event_id: @event_id, event_version: @event_version}
end
