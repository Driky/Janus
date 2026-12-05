defmodule Bot.DiscordSetup.DiscordApi do
  @moduledoc """
  The three calls to Discord's REST API that `mix discord.setup` makes, and
  what their answers mean. The HTTP request itself is the `t:get/0`
  function the caller passes in.
  """

  @typedoc "Sends a GET request and returns the status and body of the answer."
  @type get ::
          (url :: String.t(), headers :: [{String.t(), String.t()}] ->
             {:ok, status :: pos_integer(), body :: binary()} | {:error, reason :: term()})

  @doc "The bot user the token belongs to."
  @spec current_bot(get(), String.t()) :: {:ok, %{username: String.t()}}
  def current_bot(get, token) do
    {:ok, 200, body} = get.("", [{"authorization", "Bot " <> token}])
    %{"username" => username} = JSON.decode!(body)
    {:ok, %{username: username}}
  end
end
