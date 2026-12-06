defmodule Bot.Discord.Infrastructure.ServerClient do
  @moduledoc """
  The server port (`Bot.Discord.Application.Server`) over HTTP, through the
  generated client in `packages/client_ex`, at the base URL in the `:bot`
  application's `:server_base_url` (from `SERVER_BASE_URL`, see
  `config/runtime.exs`), with the API token in its `:server_api_token` (from
  `SERVER_API_TOKEN`).

  It also implements `Bot.Discord.Infrastructure.StreamCheckpoints`, the
  domain event stream's checkpoint, which the server keeps per consumer:
  those calls take the stream's own base URL and API token.

  A failed call (a ping, resolving a member's Person, saving a Discord
  server's forum channel, or loading, saving or clearing the stream's
  checkpoint) is logged here once, with its cause, as a warning, and only
  its reason goes back to the caller. A save of the checkpoint the server
  refused (a `4xx` other than `408` and `429`, see
  `Bot.Discord.Infrastructure.StreamCheckpoints.refused?/1`) is an error
  instead: the stream does not try that position again, so the checkpoint
  stays behind until a later save, of a newer position, succeeds. Members
  never see why a call failed. The line names the Discord user ID of a member whose Person could not be resolved, never their
  display name. A body in the log line is cut short: its first 500
  characters, or the first 50 entries of a decoded one.
  """

  @behaviour Bot.Discord.Application.Server
  @behaviour Bot.Discord.Infrastructure.StreamCheckpoints
  @behaviour Bot.Discord.Infrastructure.ParkedStreamMessages

  require Logger

  alias Bot.Discord.Application.Server
  alias Bot.Discord.Domain.DiscordMember
  alias Bot.Discord.Domain.ForumSetup
  alias Bot.Discord.Infrastructure.StreamCheckpoints
  alias Janus.Client.ConsumerPositionResponse
  alias Janus.Client.DiscordPersonResponse
  alias Janus.Client.DiscordServerContext
  alias Janus.Client.Error
  alias Janus.Client.ForumChannelResponse
  alias Janus.Client.Operations
  alias Janus.Client.PingResponse
  alias Janus.Client.ReportParkedStreamMessageReplayRequest
  alias Janus.Client.ReportStreamCrashRequest
  alias Janus.Client.ResolveDiscordPersonRequest
  alias Janus.Client.SaveConsumerPositionRequest
  alias Janus.Client.SetForumChannelRequest
  alias Janus.Client.StreamCrashResponse

  @ping_call %{action: "Ping to the server", response: "PingResponse"}

  # The server answers a ping in milliseconds. The bot defers its reply to
  # Discord first, so this need not fit in Discord's 3 seconds; it matches
  # the web app's.
  @timeout_ms 3_000

  @impl true
  def ping, do: ping(@timeout_ms)

  @doc """
  Pings the server like `ping/0`, giving up after `timeout_ms` milliseconds.

  `client_options` go to the generated operation with the base URL and the
  timeout, for example `:client`, the transport it calls, which tests
  replace to get an answer a real server cannot give yet.
  """
  @spec ping(pos_integer(), keyword()) :: {:ok, String.t()} | {:error, Error.reason()}
  def ping(timeout_ms, client_options \\ []) do
    options = operation_options(timeout_ms, client_options)

    case Operations.ping(options) do
      {:ok, %PingResponse{message: message}} ->
        {:ok, message}

      {:error, %Error{reason: reason} = error} ->
        Logger.warning(failure_line(@ping_call, options[:base_url], error, timeout_ms))
        {:error, reason}
    end
  end

  @impl true
  def resolve_person(member), do: resolve_person(member, @timeout_ms)

  @doc """
  Resolves the Person behind `member` like `resolve_person/1`, giving up
  after `timeout_ms` milliseconds, with `client_options` as for `ping/2`.
  """
  @spec resolve_person(DiscordMember.t(), pos_integer(), keyword()) ::
          {:ok, Server.resolved_person()} | {:error, Error.reason()}
  def resolve_person(%DiscordMember{} = member, timeout_ms, client_options \\ []) do
    options = operation_options(timeout_ms, client_options)

    request = %ResolveDiscordPersonRequest{
      discord_user_id: member.user_id,
      display_name: member.display_name,
      server: server_context(member)
    }

    case Operations.resolve_discord_person(request, options) do
      {:ok, %DiscordPersonResponse{person_id: person_id, created: created?, roles: roles}} ->
        {:ok, %{person_id: person_id, created?: created?, roles: known_roles(roles)}}

      {:error, %Error{reason: reason} = error} ->
        call = %{
          action: "Resolving the Person of Discord user #{member.user_id}",
          response: "DiscordPersonResponse"
        }

        Logger.warning(failure_line(call, options[:base_url], error, timeout_ms))
        {:error, reason}
    end
  end

  @impl true
  def set_forum_channel(member, forum_id),
    do: set_forum_channel(member, forum_id, @timeout_ms)

  @doc """
  Saves the forum channel of the Discord server `member` acts in like
  `set_forum_channel/2`, giving up after `timeout_ms` milliseconds, with
  `client_options` as for `ping/2`.
  """
  @spec set_forum_channel(DiscordMember.t(), String.t(), pos_integer(), keyword()) ::
          :ok | {:error, ForumSetup.server_failure()}
  def set_forum_channel(
        %DiscordMember{server_id: guild_id} = member,
        forum_id,
        timeout_ms,
        client_options \\ []
      ) do
    options = operation_options(timeout_ms, client_options)

    request = %SetForumChannelRequest{
      forum_channel_id: forum_id,
      discord_user_id: member.user_id,
      display_name: member.display_name,
      server: server_context(member)
    }

    case Operations.set_forum_channel(guild_id, request, options) do
      {:ok, %ForumChannelResponse{}} ->
        :ok

      {:error, %Error{reason: reason} = error} ->
        call = %{
          action: "Saving forum channel #{forum_id} of Discord server #{guild_id}",
          response: "ForumChannelResponse"
        }

        Logger.warning(failure_line(call, options[:base_url], error, timeout_ms))
        {:error, save_failure(reason)}
    end
  end

  @impl Bot.Discord.Infrastructure.StreamCheckpoints
  def load_stream_checkpoint(consumer, connection) do
    options = stream_options(connection)

    case Operations.get_consumer_position(consumer, options) do
      {:ok, %ConsumerPositionResponse{position: position}} ->
        {:ok, position}

      {:error, %Error{reason: reason} = error} ->
        call = %{
          action: "Loading the domain event stream's checkpoint of consumer #{consumer}",
          response: "ConsumerPositionResponse",
          serves: "serves no stream checkpoints"
        }

        Logger.warning(failure_line(call, options[:base_url], error, @timeout_ms))
        {:error, reason}
    end
  end

  @impl Bot.Discord.Infrastructure.StreamCheckpoints
  def save_stream_checkpoint(consumer, position, connection) do
    options = stream_options(connection)
    request = %SaveConsumerPositionRequest{position: position}

    case Operations.save_consumer_position(consumer, request, options) do
      {:ok, %ConsumerPositionResponse{}} ->
        :ok

      {:error, %Error{reason: reason} = error} ->
        call = %{
          action:
            "Saving the domain event stream's checkpoint of consumer #{consumer} " <>
              "(position #{position})",
          response: "ConsumerPositionResponse",
          serves: "serves no stream checkpoints"
        }

        log_save_failure(reason, failure_line(call, options[:base_url], error, @timeout_ms))
        {:error, reason}
    end
  end

  @impl Bot.Discord.Infrastructure.StreamCheckpoints
  def reset_stream_checkpoint(consumer, connection) do
    options = stream_options(connection)

    # The generated spec types a 204 as :ok, while the transport returns
    # {:ok, nil} for its empty body: anything but an error is the 204.
    case Operations.reset_consumer_position(consumer, options) do
      {:error, %Error{reason: reason} = error} ->
        call = %{
          action: "Clearing the domain event stream's checkpoint of consumer #{consumer}",
          response: "empty answer",
          serves: "serves no stream checkpoints"
        }

        Logger.warning(failure_line(call, options[:base_url], error, @timeout_ms))
        {:error, reason}

      _no_content ->
        :ok
    end
  end

  @impl Bot.Discord.Infrastructure.ParkedStreamMessages
  def report_stream_crash(consumer, position, error, connection) do
    options = stream_options(connection)
    request = %ReportStreamCrashRequest{position: position, error: error}

    case Operations.report_stream_crash(consumer, request, options) do
      {:ok, %StreamCrashResponse{crashes: crashes, parked: parked}} ->
        {:ok, %{crashes: crashes, parked: parked}}

      {:error, %Error{reason: reason} = error} ->
        call = %{
          action:
            "Reporting the crash of the domain event stream of consumer #{consumer} at " <>
              "position #{position}",
          response: "StreamCrashResponse",
          serves: "parks no stream messages"
        }

        Logger.error(failure_line(call, options[:base_url], error, @timeout_ms))
        {:error, reason}
    end
  end

  @impl Bot.Discord.Infrastructure.ParkedStreamMessages
  def report_replay(consumer, position, outcome, connection) do
    options = stream_options(connection)

    # The generated spec types a 204 as :ok, while the transport returns
    # {:ok, nil} for its empty body: anything but an error is the 204.
    case Operations.report_parked_stream_message_replay(
           consumer,
           position,
           replay_request(outcome),
           options
         ) do
      {:error, %Error{reason: reason} = error} ->
        call = %{
          action:
            "Reporting the outcome of the replay of the parked stream message of consumer " <>
              "#{consumer} at position #{position}",
          response: "empty answer"
        }

        Logger.error(failure_line(call, options[:base_url], error, @timeout_ms))
        {:error, reason}

      _no_content ->
        :ok
    end
  end

  defp replay_request(:handled), do: %ReportParkedStreamMessageReplayRequest{outcome: "handled"}

  defp replay_request({:failed, error}),
    do: %ReportParkedStreamMessageReplayRequest{outcome: "failed", error: error}

  # A refused save (a 4xx other than 408 and 429, whether the operation
  # lists it or not: another database's position, a consumer not the
  # token's, a server that serves no checkpoints) is not tried again, and
  # the checkpoint stays behind until a later save succeeds, so it is an
  # error. Anything else is the server away, failing for a moment or
  # asking to try later, and the stream saves again: a warning.
  defp log_save_failure(reason, line) do
    if StreamCheckpoints.refused?(reason), do: Logger.error(line), else: Logger.warning(line)
  end

  # The options of a call the domain event stream makes: its own base URL
  # and API token, which it got when it started, and the timeout.
  defp stream_options(connection) do
    [
      base_url: Keyword.fetch!(connection, :base_url),
      api_token: Keyword.fetch!(connection, :api_token),
      timeout: @timeout_ms
    ]
  end

  # What a rerun of /setup can fix, the server not answering, failing on
  # its side (a 5xx, as during a deploy) or limiting the rate (429), apart
  # from what only whoever runs the bot can: a refused token, or a request
  # the server refused or answered in a way the bot does not expect. A 403
  # is the server's role check, which a server admin's own run settles.
  defp save_failure(reason) when reason in [:unreachable, :timeout], do: :unreachable

  defp save_failure({:unexpected_status, status}) when status >= 500 or status == 429,
    do: :unreachable

  defp save_failure({:error_response, status}) when status >= 500 or status == 429,
    do: :unreachable

  defp save_failure({:error_response, 401}), do: :unauthorized
  defp save_failure({:error_response, 403}), do: :not_server_admin
  defp save_failure(_reason), do: :rejected

  # The roles this bot knows, one atom each. The server may ship a role
  # before the bot learns it: the bot leaves it out, logged at debug, as it
  # holds no meaning here yet.
  defp known_roles(roles), do: Enum.flat_map(roles, &known_role/1)

  defp known_role("server_admin"), do: [:server_admin]

  defp known_role(role) do
    Logger.debug("Left out the role #{inspect(role)}, which this bot does not know.")
    []
  end

  # Absent, not null, when the member acts outside any Discord server: the
  # encoder leaves out an optional field that is nil.
  defp server_context(%DiscordMember{server_id: nil}), do: nil

  defp server_context(%DiscordMember{server_id: server_id, server_admin?: server_admin?}),
    do: %DiscordServerContext{discord_server_id: server_id, administrator: server_admin?}

  # The options every operation gets: where the server is, the bot's API
  # token and the timeout, then the caller's `client_options`.
  defp operation_options(timeout_ms, client_options) do
    base_url = Application.get_env(:bot, :server_base_url)
    api_token = Application.get_env(:bot, :server_api_token)
    [base_url: base_url, api_token: api_token, timeout: timeout_ms] ++ client_options
  end

  # One failure line for every call to the server: what was asked (the
  # call's action), and why it failed. The response schema names what the
  # answer should have been.
  defp failure_line(call, _base_url, %Error{reason: :missing_base_url}, _timeout_ms),
    do: "#{call.action} failed: no server base URL is configured (SERVER_BASE_URL)."

  defp failure_line(call, base_url, error, timeout_ms),
    do: "#{call.action} at #{base_url} failed: #{cause(call, error, timeout_ms)}."

  defp cause(_call, %Error{reason: :unreachable, details: exception}, _timeout_ms),
    do: "the server is unreachable (#{Exception.message(exception)})"

  defp cause(_call, %Error{reason: :request_crashed, details: details}, _timeout_ms),
    do: "the request crashed: #{details}"

  defp cause(_call, %Error{reason: :timeout}, timeout_ms),
    do: "it did not answer within #{timeout_ms} ms"

  # A server that serves no checkpoints, or parks no stream messages,
  # answers their paths with 404: one older than the bot, or not the Janus
  # server at all.
  defp cause(%{serves: serves_nothing}, %Error{reason: {:unexpected_status, 404}}, _timeout_ms) do
    "it answered with status 404: the server #{serves_nothing}, so it is older than the bot, " <>
      "or SERVER_BASE_URL is not the Janus server"
  end

  defp cause(_call, %Error{reason: {:unexpected_status, status}}, _timeout_ms),
    do: "it answered with status #{status}"

  # Members see the same Down reply as for any failure; the log says what to
  # fix.
  defp cause(_call, %Error{reason: {:error_response, 401}}, _timeout_ms),
    do: "the server rejected the bot's API token (401); check SERVER_API_TOKEN"

  defp cause(_call, %Error{reason: {:error_response, status}, details: details}, _timeout_ms),
    do: "it answered with status #{status}: #{inspect_details(details)}"

  defp cause(call, %Error{reason: :invalid_body, details: details}, _timeout_ms),
    do:
      "its answer is not the #{call.response} the API spec describes: #{inspect_details(details)}"

  defp cause(_call, %Error{reason: :unsupported_type, details: details}, _timeout_ms),
    do: "the client cannot decode a type the API spec uses: #{inspect_details(details)}"

  # The body a proxy answers with may be a whole error page, written on
  # every ping: the log keeps its start.
  defp inspect_details(details), do: inspect(details, limit: 50, printable_limit: 500)
end
