defmodule Bot.DiscordSetup.DiscordApi do
  @moduledoc """
  The three calls to Discord's REST API (v10) that `mix discord.setup`
  makes, what their answers mean, and the link that adds the bot to a
  guild. The HTTP request itself is the `t:get/0` function the caller
  passes in.
  """

  @base_url "https://discord.com/api/v10"

  # Discord asks every API client for a user agent of this form, and may
  # reject a request without one.
  @user_agent "DiscordBot (https://github.com/Driky/Janus, #{Mix.Project.config()[:version]})"

  # The bot's install permissions; see invite_url/1.
  @install_permissions 292_326_296_592

  @typedoc "A guild (a Discord server) the bot is in."
  @type guild :: %{id: String.t(), name: String.t()}

  @typedoc "Sends a GET request and returns the status and body of the answer."
  @type get ::
          (url :: String.t(), headers :: [{String.t(), String.t()}] ->
             {:ok, status :: pos_integer(), body :: binary()} | {:error, reason :: term()})

  @doc "The bot user the token belongs to."
  @spec current_bot(get(), String.t()) :: {:ok, %{username: String.t()}} | {:error, String.t()}
  def current_bot(get, token) do
    fetch(get, token, "/users/@me", fn
      %{"username" => username} when is_binary(username) -> {:ok, %{username: username}}
      _other -> :error
    end)
  end

  @doc "The id of the application the bot belongs to, which the invite link needs."
  @spec current_application_id(get(), String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def current_application_id(get, token) do
    fetch(get, token, "/oauth2/applications/@me", fn
      %{"id" => id} when is_binary(id) -> {:ok, id}
      _other -> :error
    end)
  end

  @doc """
  The guilds the bot is in, in Discord's order.

  Discord returns up to 200 guilds on one page, far more than a bot made
  for testing is in, so the next pages are not fetched.
  """
  @spec current_guilds(get(), String.t()) :: {:ok, [guild()]} | {:error, String.t()}
  def current_guilds(get, token) do
    fetch(get, token, "/users/@me/guilds", fn
      guilds when is_list(guilds) -> read_guilds(guilds, [])
      _other -> :error
    end)
  end

  defp read_guilds([], read), do: {:ok, Enum.reverse(read)}

  defp read_guilds([%{"id" => id, "name" => name} | rest], read)
       when is_binary(id) and is_binary(name) do
    read_guilds(rest, [%{id: id, name: name} | read])
  end

  defp read_guilds([_not_a_guild | _rest], _read), do: :error

  @doc """
  The link that adds the bot to a guild, with the parameters of Discord's
  bot authorization flow: the `bot` scope, and `applications.commands` for
  the slash commands (Discord grants it with `bot` anyway); the
  permissions the bot needs to set up and use the forum,
  `292326296592`, which are View Channel, Send Messages, Embed Links,
  Manage Threads and Send Messages in Threads, which it gives itself on
  the forum and Discord lets it give only when it holds them in the
  server, plus Manage Channels and Manage Roles, to edit the forum and
  write its permission overwrites (see
  `docs/spikes/forum-bot-only-posts.md`), and Read Message History, to
  list the forum's closed posts when it looks for its Start here post;
  and `integration_type=0`, a
  guild install rather than a user install. It works whatever the Install
  Link setting of the application is, `None` included.
  """
  @spec invite_url(String.t()) :: String.t()
  def invite_url(application_id) do
    query =
      URI.encode_query(
        client_id: application_id,
        scope: "bot applications.commands",
        permissions: @install_permissions,
        integration_type: 0
      )

    "https://discord.com/oauth2/authorize?" <> query
  end

  # Sends the request, then reads the JSON of a successful answer with
  # `read`, which returns :error when the JSON lacks what it needs.
  defp fetch(get, token, path, read) do
    with {:ok, body} <- answer(get.(@base_url <> path, headers(token)), path) do
      body |> decode_with(read) |> not_discord_unless_read(path)
    end
  end

  defp decode_with(body, read) do
    case JSON.decode(body) do
      {:ok, decoded} -> read.(decoded)
      {:error, _reason} -> :error
    end
  end

  defp not_discord_unless_read({:ok, value}, _path), do: {:ok, value}

  defp not_discord_unless_read(:error, path) do
    {:error,
     "Discord's answer to GET #{path} is not what Discord sends. " <>
       "A proxy or a captive portal may be answering in its place."}
  end

  defp answer({:ok, 200, body}, _path), do: {:ok, body}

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
