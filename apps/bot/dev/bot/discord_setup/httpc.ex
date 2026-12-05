defmodule Bot.DiscordSetup.Httpc do
  @moduledoc """
  The HTTP requests of `mix discord.setup`, with OTP's `:httpc`, so the task
  needs no dependency. TLS checks the server's certificate against the
  operating system's trusted certificates and its host name.

  Requests go through the proxy that `HTTPS_PROXY` (or `https_proxy`) names,
  as Mix and Hex do, except to the hosts `NO_PROXY` lists. A proxy that
  asks for a user name and password is not supported.
  """

  # A profile of its own keeps the proxy settings away from any other user
  # of :httpc in the same VM, such as Mix.
  @profile :discord_setup

  @doc """
  Sends a GET request. Matches `t:Bot.DiscordSetup.DiscordApi.get/0`.
  """
  @spec get(String.t(), [{String.t(), String.t()}]) ::
          {:ok, pos_integer(), binary()} | {:error, term()}
  def get(url, headers) do
    {:ok, _started} = Application.ensure_all_started([:inets, :ssl])
    :ok = start_profile()
    :ok = :httpc.set_options(proxy_options(System.get_env()), @profile)

    request = {String.to_charlist(url), Enum.map(headers, &charlist_header/1)}
    http_options = [ssl: tls_options(), connect_timeout: 10_000, timeout: 20_000]

    case :httpc.request(:get, request, http_options, [body_format: :binary], @profile) do
      {:ok, {{_version, status, _reason}, _headers, body}} -> {:ok, status, body}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  The `:httpc` options that send requests through the proxy the environment
  variables `env` name, if any.
  """
  @spec proxy_options(%{optional(String.t()) => String.t()}) :: keyword()
  def proxy_options(env) do
    case env |> variable("HTTPS_PROXY") |> to_string() |> URI.parse() do
      %URI{host: host, port: port} when is_binary(host) and is_integer(port) ->
        [https_proxy: {{String.to_charlist(host), port}, no_proxy(env)}]

      _no_proxy ->
        []
    end
  end

  defp no_proxy(env) do
    case variable(env, "NO_PROXY") do
      nil -> []
      hosts -> hosts |> String.split(",", trim: true) |> Enum.map(&String.to_charlist/1)
    end
  end

  # The uppercase name wins, as in Mix; an empty value counts as unset.
  defp variable(env, name) do
    Enum.find([env[name], env[String.downcase(name)]], &(&1 not in [nil, ""]))
  end

  defp start_profile do
    case :inets.start(:httpc, profile: @profile) do
      {:ok, _pid} -> :ok
      {:error, {:already_started, _pid}} -> :ok
    end
  end

  defp tls_options do
    [
      verify: :verify_peer,
      cacerts: :public_key.cacerts_get(),
      customize_hostname_check: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)]
    ]
  end

  defp charlist_header({name, value}), do: {String.to_charlist(name), String.to_charlist(value)}
end
