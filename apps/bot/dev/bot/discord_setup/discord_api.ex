defmodule Bot.DiscordSetup.DiscordApi do
  @moduledoc """
  The three calls to Discord's REST API that `mix discord.setup` makes, and
  what their answers mean. The HTTP request itself is the `t:get/0`
  function the caller passes in.
  """

  @base_url "https://discord.com/api/v10"

  # Discord asks every API client for a user agent of this form, and may
  # reject a request without one.
  @user_agent "DiscordBot (https://github.com/Driky/Janus, #{Mix.Project.config()[:version]})"

  @typedoc "Sends a GET request and returns the status and body of the answer."
  @type get ::
          (url :: String.t(), headers :: [{String.t(), String.t()}] ->
             {:ok, status :: pos_integer(), body :: binary()} | {:error, reason :: term()})

  @doc "The bot user the token belongs to."
  @spec current_bot(get(), String.t()) :: {:ok, %{username: String.t()}} | {:error, String.t()}
  def current_bot(get, token) do
    with {:ok, %{"username" => username}} <- fetch(get, token, "/users/@me") do
      {:ok, %{username: username}}
    end
  end

  defp fetch(get, token, path) do
    get.(@base_url <> path, headers(token)) |> answer(path)
  end

  defp answer({:ok, 200, body}, _path), do: {:ok, JSON.decode!(body)}

  defp answer({:ok, 401, _body}, _path) do
    {:error,
     """
     Discord rejected the bot token (401 Unauthorized). It is mistyped, or it \
     was reset after you copied it. Reset it on the Bot tab of the application \
     in the Discord Developer Portal, then run mix discord.setup again.\
     """}
  end

  defp answer({:ok, status, body}, path) do
    {:error, "Discord answered GET #{path} with status #{status}#{discord_message(body)}"}
  end

  # The reason comes from the HTTP client and never holds the request, so
  # the token stays out of the message.
  defp answer({:error, reason}, path) do
    {:error,
     "Could not reach Discord for GET #{path}: #{inspect(reason)}. " <>
       "Check your network connection, and HTTPS_PROXY if you use a proxy."}
  end

  # Discord's error bodies are JSON with a message; one from a proxy or
  # Cloudflare in front of it may be anything, so it is left out.
  defp discord_message(body) do
    case JSON.decode(body) do
      {:ok, %{"message" => message}} when is_binary(message) -> ": " <> message
      _no_message -> "."
    end
  end

  defp headers(token) do
    [{"authorization", "Bot " <> token}, {"user-agent", @user_agent}]
  end
end
