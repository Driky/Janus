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
  @spec current_bot(get(), String.t()) :: {:ok, %{username: String.t()}}
  def current_bot(get, token) do
    {:ok, 200, body} = get.(@base_url <> "/users/@me", headers(token))
    %{"username" => username} = JSON.decode!(body)
    {:ok, %{username: username}}
  end

  defp headers(token) do
    [{"authorization", "Bot " <> token}, {"user-agent", @user_agent}]
  end
end
