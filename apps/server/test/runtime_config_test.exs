defmodule Server.RuntimeConfigTest do
  # Sets environment variables, which the whole VM shares.
  use ExUnit.Case, async: false

  @runtime_config Path.expand("../config/runtime.exs", __DIR__)

  # What production must set before config/runtime.exs can be read; the
  # values only need the right shape.
  @required_env %{
    "DATABASE_URL" => "ecto://janus:secret@db.internal/janus",
    "SECRET_KEY_BASE" => String.duplicate("k", 64),
    "PHX_HOST" => "janus.example.test",
    "BOT_API_TOKEN" => String.duplicate("b", 32),
    "WEB_API_TOKEN" => String.duplicate("w", 32)
  }

  setup do
    previous_env = Map.new(@required_env, fn {name, _value} -> {name, System.get_env(name)} end)
    System.put_env(@required_env)
    on_exit(fn -> Enum.each(previous_env, &set_env/1) end)
  end

  # The proxy and the other containers reach the server over IPv4, and
  # binding the IPv6 wildcard fails with :eafnosupport on a host whose kernel
  # has no IPv6 support, so the release would not start there.
  test "binds the production endpoint to every IPv4 address" do
    ipv4_any = {0, 0, 0, 0}

    config = Config.Reader.read!(@runtime_config, env: :prod)

    assert config[:janus_server][ServerWeb.Endpoint][:http][:ip] == ipv4_any
  end

  # force_ssl redirects plain HTTP requests to the endpoint's host, so a
  # silent default would send every client to a host that is not ours.
  test "refuses to read the production config without PHX_HOST" do
    missing_variable = "PHX_HOST"
    System.delete_env(missing_variable)

    error = assert_raise RuntimeError, fn -> Config.Reader.read!(@runtime_config, env: :prod) end

    assert error.message =~ missing_variable
  end

  test "gives each client the API token its variable holds" do
    expected_tokens = [bot: @required_env["BOT_API_TOKEN"], web: @required_env["WEB_API_TOKEN"]]

    config = Config.Reader.read!(@runtime_config, env: :prod)

    assert config[:janus_server][:api_tokens] == expected_tokens
  end

  for variable <- ["BOT_API_TOKEN", "WEB_API_TOKEN"],
      {label, value} <- [{"unset", nil}, {"empty", ""}] do
    test "refuses to read the production config when #{variable} is #{label}" do
      variable = unquote(variable)
      value = unquote(value)
      expected_message = "environment variable #{variable} is missing"
      set_env({variable, value})

      error =
        assert_raise RuntimeError, fn -> Config.Reader.read!(@runtime_config, env: :prod) end

      assert error.message =~ expected_message
    end
  end

  for variable <- ["BOT_API_TOKEN", "WEB_API_TOKEN"] do
    test "refuses a #{variable} shorter than 32 characters" do
      variable = unquote(variable)
      short_token = String.duplicate("s", 31)
      expected_message = "#{variable} must be at least 32 characters long"
      set_env({variable, short_token})

      error =
        assert_raise RuntimeError, fn -> Config.Reader.read!(@runtime_config, env: :prod) end

      assert error.message =~ expected_message
    end
  end

  # Anything outside 0x21 to 0x7E would break the Authorization header, or
  # inject another header or line into the request.
  for variable <- ["BOT_API_TOKEN", "WEB_API_TOKEN"],
      {label, character} <- [
        {"a space", " "},
        {"a tab", "\t"},
        {"a newline", "\n"},
        {"a delete character", <<0x7F>>},
        {"a non-ASCII character", "é"}
      ] do
    test "refuses a #{variable} with #{label}" do
      variable = unquote(variable)
      token = String.duplicate("t", 32) <> unquote(character) <> String.duplicate("t", 32)
      expected_message = "#{variable} must hold visible ASCII characters only"
      set_env({variable, token})

      error =
        assert_raise RuntimeError, fn -> Config.Reader.read!(@runtime_config, env: :prod) end

      assert error.message =~ expected_message
    end
  end

  # The development defaults are in the repository, so anyone could call a
  # production server that kept one. Either client's default is refused in
  # either variable: pasting the web app's default into BOT_API_TOKEN would
  # otherwise let anyone call the server as the bot.
  for variable <- ["BOT_API_TOKEN", "WEB_API_TOKEN"],
      {client, dev_default} <- [
        {"bot", "dev-only-bot-api-token-not-for-production"},
        {"web app", "dev-only-web-api-token-not-for-production"}
      ] do
    test "refuses a #{variable} that is the #{client}'s development default" do
      variable = unquote(variable)
      expected_message = "#{variable} must not be a development default"
      set_env({variable, unquote(dev_default)})

      error =
        assert_raise RuntimeError, fn -> Config.Reader.read!(@runtime_config, env: :prod) end

      assert error.message =~ expected_message
    end
  end

  # With one token for both clients, revoking one client's would revoke the
  # other's too.
  test "refuses the same token for both clients" do
    shared_token = String.duplicate("x", 32)
    expected_message = "BOT_API_TOKEN and WEB_API_TOKEN must differ"
    System.put_env(%{"BOT_API_TOKEN" => shared_token, "WEB_API_TOKEN" => shared_token})

    error = assert_raise RuntimeError, fn -> Config.Reader.read!(@runtime_config, env: :prod) end

    assert error.message =~ expected_message
  end

  # The boot error goes to the deploy logs, so it never shows the value, even
  # a refused one, which may be a real token pasted with a stray character.
  for {label, variables, value} <- [
        {"too short", %{"BOT_API_TOKEN" => "sentinel-short-token"}, "sentinel-short-token"},
        {"with a space", %{"BOT_API_TOKEN" => "sentinel-token-0123456789abcdef 0123456789"},
         "sentinel-token-0123456789abcdef"},
        {"its development default",
         %{"WEB_API_TOKEN" => "dev-only-web-api-token-not-for-production"},
         "dev-only-web-api-token-not-for-production"},
        {"shared by both clients",
         %{
           "BOT_API_TOKEN" => "sentinel-shared-token-0123456789abcdef",
           "WEB_API_TOKEN" => "sentinel-shared-token-0123456789abcdef"
         }, "sentinel-shared-token-0123456789abcdef"}
      ] do
    test "keeps the value out of the message when it refuses a token #{label}" do
      value = unquote(value)
      System.put_env(unquote(Macro.escape(variables)))

      error =
        assert_raise RuntimeError, fn -> Config.Reader.read!(@runtime_config, env: :prod) end

      refute error.message =~ value
    end
  end

  # The bot's and the web app's development defaults for SERVER_API_TOKEN, so
  # the three apps work together in development with nothing set.
  test "falls back to the development tokens in development" do
    expected_tokens = [
      bot: "dev-only-bot-api-token-not-for-production",
      web: "dev-only-web-api-token-not-for-production"
    ]

    System.delete_env("BOT_API_TOKEN")
    System.delete_env("WEB_API_TOKEN")

    config = Config.Reader.read!(@runtime_config, env: :dev)

    assert config[:janus_server][:api_tokens] == expected_tokens
  end

  test "uses the tokens the variables hold in development" do
    expected_tokens = [bot: @required_env["BOT_API_TOKEN"], web: @required_env["WEB_API_TOKEN"]]

    config = Config.Reader.read!(@runtime_config, env: :dev)

    assert config[:janus_server][:api_tokens] == expected_tokens
  end

  # The same shape rule as in production, so a token that works in
  # development works once deployed.
  for {label, token} <- [
        {"shorter than 32 characters", String.duplicate("s", 31)},
        {"with a space", String.duplicate("t", 32) <> " "}
      ] do
    test "refuses a token #{label} in development" do
      token = unquote(token)
      variable = "BOT_API_TOKEN"
      set_env({variable, token})

      error = assert_raise RuntimeError, fn -> Config.Reader.read!(@runtime_config, env: :dev) end

      assert error.message =~ variable
    end
  end

  defp set_env({name, nil}), do: System.delete_env(name)
  defp set_env({name, value}), do: System.put_env(name, value)
end
