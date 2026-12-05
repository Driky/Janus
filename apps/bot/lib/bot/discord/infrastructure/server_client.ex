defmodule Bot.Discord.Infrastructure.ServerClient do
  @moduledoc """
  The server port (`Bot.Discord.Application.Server`) over HTTP, through the
  generated client in `packages/client_ex`, at the base URL in the `:bot`
  application's `:server_base_url` (from `SERVER_BASE_URL`, see
  `config/runtime.exs`), with the API token in its `:server_api_token` (from
  `SERVER_API_TOKEN`).

  A failed ping is logged here with its cause, as a warning, and only its
  reason goes back to the use case: members see that the ping failed, never
  why. A body in the log line is cut short: its first 500 characters, or
  the first 50 entries of a decoded one.
  """

  @behaviour Bot.Discord.Application.Server

  require Logger

  alias Bot.Discord.Domain.DiscordMember
  alias Janus.Client.DiscordPersonResponse
  alias Janus.Client.Error
  alias Janus.Client.Operations
  alias Janus.Client.PingResponse
  alias Janus.Client.ResolveDiscordPersonRequest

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
    base_url = Application.get_env(:bot, :server_base_url)
    api_token = Application.get_env(:bot, :server_api_token)
    options = [base_url: base_url, api_token: api_token, timeout: timeout_ms] ++ client_options

    case Operations.ping(options) do
      {:ok, %PingResponse{message: message}} ->
        {:ok, message}

      {:error, %Error{reason: reason} = error} ->
        Logger.warning(failure_line(base_url, error, timeout_ms))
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
          {:ok, %{person_id: String.t(), created?: boolean()}} | {:error, Error.reason()}
  def resolve_person(%DiscordMember{} = member, timeout_ms, client_options \\ []) do
    base_url = Application.get_env(:bot, :server_base_url)
    api_token = Application.get_env(:bot, :server_api_token)
    options = [base_url: base_url, api_token: api_token, timeout: timeout_ms] ++ client_options

    request = %ResolveDiscordPersonRequest{
      discord_user_id: member.user_id,
      display_name: member.display_name
    }

    {:ok, %DiscordPersonResponse{person_id: person_id, created: created?}} =
      Operations.resolve_discord_person(request, options)

    {:ok, %{person_id: person_id, created?: created?}}
  end

  defp failure_line(_base_url, %Error{reason: :missing_base_url}, _timeout_ms),
    do: "Ping to the server failed: no server base URL is configured (SERVER_BASE_URL)."

  defp failure_line(base_url, error, timeout_ms),
    do: "Ping to the server at #{base_url} failed: #{cause(error, timeout_ms)}."

  defp cause(%Error{reason: :unreachable, details: exception}, _timeout_ms),
    do: "the server is unreachable (#{Exception.message(exception)})"

  defp cause(%Error{reason: :request_crashed, details: details}, _timeout_ms),
    do: "the request crashed: #{details}"

  defp cause(%Error{reason: :timeout}, timeout_ms),
    do: "it did not answer within #{timeout_ms} ms"

  defp cause(%Error{reason: {:unexpected_status, status}}, _timeout_ms),
    do: "it answered with status #{status}"

  # Members see the same Down reply as for any failure; the log says what to
  # fix.
  defp cause(%Error{reason: {:error_response, 401}}, _timeout_ms),
    do: "the server rejected the bot's API token (401); check SERVER_API_TOKEN"

  defp cause(%Error{reason: {:error_response, status}, details: details}, _timeout_ms),
    do: "it answered with status #{status}: #{inspect_details(details)}"

  defp cause(%Error{reason: :invalid_body, details: details}, _timeout_ms),
    do: "its answer is not the PingResponse the API spec describes: #{inspect_details(details)}"

  defp cause(%Error{reason: :unsupported_type, details: details}, _timeout_ms),
    do: "the client cannot decode a type the API spec uses: #{inspect_details(details)}"

  # The body a proxy answers with may be a whole error page, written on
  # every ping: the log keeps its start.
  defp inspect_details(details), do: inspect(details, limit: 50, printable_limit: 500)
end
