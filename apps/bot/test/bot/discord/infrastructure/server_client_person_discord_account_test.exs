defmodule Bot.Discord.Infrastructure.ServerClientPersonDiscordAccountTest do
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

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"

  setup do
    bypass = Bypass.open()
    Application.put_env(:bot, :server_base_url, "http://localhost:#{bypass.port}")
    on_exit(fn -> Application.delete_env(:bot, :server_base_url) end)
    {:ok, bypass: bypass, base_url: "http://localhost:#{bypass.port}"}
  end

  # InterestDeclared names the Person by PersonId alone; the bot mentions
  # them by their Discord account to make them follow the event's post.
  test "get_person_discord_account reads the Discord user ID of the Person's Discord account",
       %{bypass: bypass} do
    discord_user_id = "80351110224678912"
    body = JSON.encode!(%{"discord_user_id" => discord_user_id, "display_name" => "Ada"})

    Bypass.expect_once(
      bypass,
      "GET",
      "/api/persons/#{@person_id}/discord-account",
      &respond(&1, 200, body)
    )

    assert ServerClient.get_person_discord_account(@person_id, @answer_timeout_ms) ==
             {:ok, discord_user_id}
  end

  # The follow reads the Discord account alone: a server older than the
  # display name, which answers without it, still gives the follow its
  # Discord account.
  test "get_person_discord_account reads the Discord user ID from an answer without a display name",
       %{bypass: bypass} do
    discord_user_id = "80351110224678912"
    body = JSON.encode!(%{"discord_user_id" => discord_user_id})

    Bypass.expect_once(
      bypass,
      "GET",
      "/api/persons/#{@person_id}/discord-account",
      &respond(&1, 200, body)
    )

    assert ServerClient.get_person_discord_account(@person_id, @answer_timeout_ms) ==
             {:ok, discord_user_id}
  end

  # ParticipantWithdrew names the participant by PersonId alone; the bot
  # names them to the organizers by a mention of their Discord account, or
  # by their display name when they have none.
  test "get_person_discord_account_and_name reads the Person's Discord user ID and display name",
       %{bypass: bypass} do
    discord_user_id = "80351110224678912"
    body = JSON.encode!(%{"discord_user_id" => discord_user_id, "display_name" => "Ada"})
    expected_account = %{discord_user_id: discord_user_id, display_name: "Ada"}

    Bypass.expect_once(
      bypass,
      "GET",
      "/api/persons/#{@person_id}/discord-account",
      &respond(&1, 200, body)
    )

    assert ServerClient.get_person_discord_account_and_name(@person_id, @answer_timeout_ms) ==
             {:ok, expected_account}
  end

  describe "get_person_discord_account gives a coarse reason and logs why it failed" do
    for {label, status, body, expected_reason} <- [
          {"no Person under the PersonId", 404,
           ~s({"errors":{"detail":"Not Found","reason":"person_not_found"}}), :not_found},
          # A server older than the operation answers a 404 without the
          # reason: not a Person gone, so the follow fails and is retried
          # once the server is current.
          {"a 404 that does not say the Person is gone", 404,
           ~s({"errors":{"detail":"Not Found"}}), :rejected},
          {"a failure on the server's side", 503, ~s({"errors":{}}), :unavailable},
          {"a limit on the bot's rate", 429, ~s({"errors":{}}), :unavailable},
          {"a refused API token", 401, ~s({"errors":{"detail":"Unauthorized"}}), :rejected}
        ] do
      test "when the server answers #{label}", %{bypass: bypass, base_url: base_url} do
        expected_reason = unquote(expected_reason)

        expected_line =
          "[warning] Reading the Discord account of Person #{@person_id} at #{base_url} failed: "

        Bypass.expect_once(
          bypass,
          "GET",
          "/api/persons/#{@person_id}/discord-account",
          &respond(&1, unquote(status), unquote(body))
        )

        {result, log} =
          with_log(fn ->
            ServerClient.get_person_discord_account(@person_id, @answer_timeout_ms)
          end)

        assert {result, log =~ expected_line} == {{:error, expected_reason}, true}
      end
    end
  end

  defp respond(conn, status, body) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.resp(status, body)
  end
end
