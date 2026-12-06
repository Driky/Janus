defmodule Janus.Client.Operations do
  @moduledoc """
  Provides API endpoints related to operations
  """

  @default_client Janus.Client.Client

  @doc """
  Read the checkpoint a consumer of the domain event stream saved
  """
  @spec get_consumer_position(consumer :: String.t(), opts :: keyword) ::
          {:ok, Janus.Client.ConsumerPositionResponse.t()} | {:error, Janus.Client.Error.t()}
  def get_consumer_position(consumer, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [consumer: consumer],
      call: {Janus.Client.Operations, :get_consumer_position},
      url: "/api/domain-events/consumers/#{consumer}/position",
      method: :get,
      response: [
        {200, {Janus.Client.ConsumerPositionResponse, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {403, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}}
      ],
      opts: opts
    })
  end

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
  Clear a consumer's checkpoint, so that it reads the stream from the start

  Clearing a consumer that has no checkpoint is no error: the answer is the same.
  """
  @spec reset_consumer_position(consumer :: String.t(), opts :: keyword) ::
          :ok | {:error, Janus.Client.Error.t()}
  def reset_consumer_position(consumer, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [consumer: consumer],
      call: {Janus.Client.Operations, :reset_consumer_position},
      url: "/api/domain-events/consumers/#{consumer}/position",
      method: :delete,
      response: [
        {204, :null},
        {401, {Janus.Client.ErrorResponse, :t}},
        {403, {Janus.Client.ErrorResponse, :t}},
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

  @doc """
  Save a consumer's checkpoint, replacing the one before

  ## Request Body

  **Content Types**: `application/json`

  The position of the last message the consumer dealt with
  """
  @spec save_consumer_position(
          consumer :: String.t(),
          body :: Janus.Client.SaveConsumerPositionRequest.t(),
          opts :: keyword
        ) :: {:ok, Janus.Client.ConsumerPositionResponse.t()} | {:error, Janus.Client.Error.t()}
  def save_consumer_position(consumer, body, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [consumer: consumer, body: body],
      call: {Janus.Client.Operations, :save_consumer_position},
      url: "/api/domain-events/consumers/#{consumer}/position",
      body: body,
      method: :put,
      request: [{"application/json", {Janus.Client.SaveConsumerPositionRequest, :t}}],
      response: [
        {200, {Janus.Client.ConsumerPositionResponse, :t}},
        {400, {Janus.Client.ErrorResponse, :t}},
        {401, {Janus.Client.ErrorResponse, :t}},
        {403, {Janus.Client.ErrorResponse, :t}},
        {406, {Janus.Client.ErrorResponse, :t}},
        {413, {Janus.Client.ErrorResponse, :t}},
        {422, {Janus.Client.ValidationErrorResponse, :t}},
        {503, {Janus.Client.ErrorResponse, :t}}
      ],
      opts: opts
    })
  end

  @doc """
  Set the forum channel a Discord server's bot posts events in, replacing any before

  ## Request Body

  **Content Types**: `application/json`

  The forum channel, already locked by the bot
  """
  @spec set_forum_channel(
          discord_server_id :: String.t(),
          body :: Janus.Client.SetForumChannelRequest.t(),
          opts :: keyword
        ) :: {:ok, Janus.Client.ForumChannelResponse.t()} | {:error, Janus.Client.Error.t()}
  def set_forum_channel(discord_server_id, body, opts \\ []) do
    client = opts[:client] || @default_client

    client.request(%{
      args: [discord_server_id: discord_server_id, body: body],
      call: {Janus.Client.Operations, :set_forum_channel},
      url: "/api/discord-servers/#{discord_server_id}/forum-channel",
      body: body,
      method: :put,
      request: [{"application/json", {Janus.Client.SetForumChannelRequest, :t}}],
      response: [
        {200, {Janus.Client.ForumChannelResponse, :t}},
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
