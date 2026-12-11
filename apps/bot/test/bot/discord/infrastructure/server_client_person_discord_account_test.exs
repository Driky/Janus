defmodule Bot.Discord.Infrastructure.ServerClientPersonDiscordAccountTest do
  # Not async: the tests set the server's base URL in the application
  # environment, which the client reads.
  use ExUnit.Case, async: false

  alias Bot.Discord.Infrastructure.ServerClient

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
    body = JSON.encode!(%{"discord_user_id" => discord_user_id})

    Bypass.expect_once(
      bypass,
      "GET",
      "/api/persons/#{@person_id}/discord-account",
      &respond(&1, 200, body)
    )

    assert ServerClient.get_person_discord_account(@person_id) == {:ok, discord_user_id}
  end

  defp respond(conn, status, body) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.resp(status, body)
  end
end
