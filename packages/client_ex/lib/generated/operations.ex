defmodule Janus.Client.Operations do
  @moduledoc """
  Provides API endpoints related to operations
  """

  @default_client Janus.Client.Client

  @doc """
  Check that the server answers
  """
  @spec ping(opts :: keyword) ::
          {:ok, Janus.Client.PingResponse.t()} | {:error, Janus.Client.Error.t()}
  def ping(opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [],
      call: {Janus.Client.Operations, :ping},
      url: "/api/ping",
      method: :get,
      response: [
        {200, {Janus.Client.PingResponse, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Resolve the Person behind a Discord account, creating it on first sight

  ## Request Body

  **Content Types**: `application/json`

  The member's Discord account
  """
  @spec resolve_discord_person(
          body :: Janus.Client.ResolveDiscordPersonRequest.t(),
          opts :: keyword
        ) :: {:ok, Janus.Client.DiscordPersonResponse.t()} | {:error, Janus.Client.Error.t()}
  def resolve_discord_person(body, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [body: body],
      call: {Janus.Client.Operations, :resolve_discord_person},
      url: "/api/persons/discord",
      body: body,
      method: :post,
      request: [{"application/json", {Janus.Client.ResolveDiscordPersonRequest, :t}}],
      response: [
        {200, {Janus.Client.DiscordPersonResponse, :t}},
        {201, {Janus.Client.DiscordPersonResponse, :t}},
        {400, {Janus.Client.ErrorResponse, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {403, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {413, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}}
      ],
      opts: opts
    })
  end
end
