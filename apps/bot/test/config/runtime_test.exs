defmodule Bot.RuntimeConfigTest do
  # Not async: the tests set the operating system's environment variables,
  # which every process shares.
  use ExUnit.Case, async: false

  @runtime_file "config/runtime.exs"
  @variables ["DISCORD_BOT_TOKEN", "DISCORD_TEST_GUILD_ID", "SERVER_BASE_URL", "SERVER_API_TOKEN"]

  # Each test starts from a known environment and puts the developer's own
  # values back afterwards, without ever reading them into an assertion.
  setup do
    saved = Map.new(@variables, &{&1, System.get_env(&1)})
    Enum.each(@variables, &System.delete_env/1)
    System.put_env("DISCORD_BOT_TOKEN", "not-a-real-token")
    System.put_env("SERVER_API_TOKEN", "not-a-real-api-token-0123456789abcdef")

    on_exit(fn ->
      Enum.each(saved, fn
        {name, nil} -> System.delete_env(name)
        {name, value} -> System.put_env(name, value)
      end)
    end)
  end

  describe "SERVER_BASE_URL" do
    test "sets the server's base URL" do
      server_base_url = "https://janus.example.com"

      System.put_env("SERVER_BASE_URL", server_base_url)
      config = Config.Reader.read!(@runtime_file, env: :prod)

      assert get_in(config, [:bot, :server_base_url]) == server_base_url
    end

    for {label, variables} <- [{"unset", %{}}, {"empty", %{"SERVER_BASE_URL" => ""}}] do
      test "refuses to start in production when it is #{label}" do
        variables = unquote(Macro.escape(variables))
        expected_message = ~r/environment variable SERVER_BASE_URL is missing/

        System.put_env(variables)

        assert_raise RuntimeError, expected_message, fn ->
          Config.Reader.read!(@runtime_file, env: :prod)
        end
      end
    end

    # Where `mix phx.server` listens, as for the web app in development.
    test "falls back to the local server in development when unset" do
      expected_url = "http://localhost:4000"

      config = Config.Reader.read!(@runtime_file, env: :dev)

      assert get_in(config, [:bot, :server_base_url]) == expected_url
    end

    for value <- [
          "janus.example.com",
          "localhost:4000",
          "/api",
          "http://",
          "ftp://janus.example.com",
          "http://janus example.com"
        ] do
      test "refuses #{inspect(value)}, which is not an absolute http or https URL" do
        value = unquote(value)
        expected_message = ~r/SERVER_BASE_URL must be an absolute http or https URL/

        System.put_env("SERVER_BASE_URL", value)

        assert_raise RuntimeError, expected_message, fn ->
          Config.Reader.read!(@runtime_file, env: :prod)
        end
      end
    end

    # User information would be written into every failed ping's log line,
    # and the client appends the operation's path to the base URL, which a
    # query or a fragment would end up in front of.
    for {label, value} <- [
          {"user information", "http://janus:secret@server:4000"},
          {"a query", "http://server:4000?tenant=1"},
          {"an empty query", "http://server:4000?"},
          {"a fragment", "http://server:4000#ping"}
        ] do
      test "refuses a URL with #{label}" do
        value = unquote(value)

        expected_message =
          ~r/SERVER_BASE_URL must not contain user information, a query or a fragment/

        System.put_env("SERVER_BASE_URL", value)

        assert_raise RuntimeError, expected_message, fn ->
          Config.Reader.read!(@runtime_file, env: :prod)
        end
      end
    end

    # URI.new/1 accepts any port number, and the client would then crash on
    # every ping for the life of the deploy.
    for value <- ["http://server:0", "http://server:99999"] do
      test "refuses #{inspect(value)}, whose port is out of range" do
        value = unquote(value)
        expected_message = ~r/SERVER_BASE_URL must have a port from 1 to 65535/

        System.put_env("SERVER_BASE_URL", value)

        assert_raise RuntimeError, expected_message, fn ->
          Config.Reader.read!(@runtime_file, env: :prod)
        end
      end
    end

    # The boot error goes to stdout and the deploy logs, so it leaves the
    # value out, whichever check refuses it.
    for value <- [
          "http://janus:s3cret@server:4000",
          "htps://janus:s3cret@server:4000",
          "ftp://janus:s3cret@server"
        ] do
      test "keeps the password out of the message when it refuses #{inspect(value)}" do
        value = unquote(value)
        password = "s3cret"

        System.put_env("SERVER_BASE_URL", value)

        error =
          assert_raise RuntimeError, fn ->
            Config.Reader.read!(@runtime_file, env: :prod)
          end

        refute Exception.message(error) =~ password
      end
    end
  end

  describe "SERVER_API_TOKEN" do
    # The server's development default for BOT_API_TOKEN, so the bot and the
    # server work together in development with nothing set.
    test "falls back to the development token in development when unset" do
      expected_token = "dev-only-bot-api-token-not-for-production"

      System.delete_env("SERVER_API_TOKEN")

      config = Config.Reader.read!(@runtime_file, env: :dev)

      assert get_in(config, [:bot, :server_api_token]) == expected_token
    end

    for {label, variables} <- [{"unset", %{}}, {"empty", %{"SERVER_API_TOKEN" => ""}}] do
      test "refuses to start in production when it is #{label}" do
        variables = unquote(Macro.escape(variables))
        expected_message = ~r/environment variable SERVER_API_TOKEN is missing/

        System.put_env("SERVER_BASE_URL", "https://janus.example.com")
        System.delete_env("SERVER_API_TOKEN")
        System.put_env(variables)

        assert_raise RuntimeError, expected_message, fn ->
          Config.Reader.read!(@runtime_file, env: :prod)
        end
      end
    end

    test "refuses a token shorter than 32 characters" do
      short_token = String.duplicate("s", 31)
      expected_message = ~r/SERVER_API_TOKEN must be at least 32 characters long/

      System.put_env(%{
        "SERVER_BASE_URL" => "https://janus.example.com",
        "SERVER_API_TOKEN" => short_token
      })

      assert_raise RuntimeError, expected_message, fn ->
        Config.Reader.read!(@runtime_file, env: :prod)
      end
    end

    # Anything outside 0x21 to 0x7E would break the Authorization header, or
    # inject another header or line into the request.
    for {label, character} <- [
          {"a space", " "},
          {"a tab", "\t"},
          {"a newline", "\n"},
          {"a delete character", <<0x7F>>},
          {"a non-ASCII character", "é"}
        ] do
      test "refuses a token with #{label}" do
        token = String.duplicate("t", 32) <> unquote(character) <> String.duplicate("t", 32)
        expected_message = ~r/SERVER_API_TOKEN must hold visible ASCII characters only/

        System.put_env(%{
          "SERVER_BASE_URL" => "https://janus.example.com",
          "SERVER_API_TOKEN" => token
        })

        assert_raise RuntimeError, expected_message, fn ->
          Config.Reader.read!(@runtime_file, env: :prod)
        end
      end
    end

    # The server refuses either client's development default in production,
    # so a bot deployed with one would start and then answer Down to every
    # ping; failing the deploy says what is wrong at once.
    for {label, dev_token} <- [
          {"the bot's", "dev-only-bot-api-token-not-for-production"},
          {"the web app's", "dev-only-web-api-token-not-for-production"}
        ] do
      test "refuses #{label} development token in production" do
        dev_token = unquote(dev_token)
        expected_message = ~r/SERVER_API_TOKEN must not be the development default/

        System.put_env(%{
          "SERVER_BASE_URL" => "https://janus.example.com",
          "SERVER_API_TOKEN" => dev_token
        })

        assert_raise RuntimeError, expected_message, fn ->
          Config.Reader.read!(@runtime_file, env: :prod)
        end
      end
    end

    # The same shape rule as in production, so a token that works in
    # development works once deployed.
    test "refuses a token that breaks the shape rule in development too" do
      short_token = String.duplicate("s", 31)
      expected_message = ~r/SERVER_API_TOKEN must be at least 32 characters long/

      System.put_env("SERVER_API_TOKEN", short_token)

      assert_raise RuntimeError, expected_message, fn ->
        Config.Reader.read!(@runtime_file, env: :dev)
      end
    end

    # The boot error goes to stdout and the deploy logs, so it leaves the
    # value out, which may be a real token pasted with a stray character.
    for {label, value, sentinel} <- [
          {"too short", "sentinel-short-token", "sentinel-short-token"},
          {"with a space", "sentinel-token-0123456789abcdef 0123456789",
           "sentinel-token-0123456789abcdef"}
        ] do
      test "keeps the value out of the message when it refuses a token #{label}" do
        sentinel = unquote(sentinel)

        System.put_env(%{
          "SERVER_BASE_URL" => "https://janus.example.com",
          "SERVER_API_TOKEN" => unquote(value)
        })

        error =
          assert_raise RuntimeError, fn -> Config.Reader.read!(@runtime_file, env: :prod) end

        refute Exception.message(error) =~ sentinel
      end
    end

    test "sets the token the bot sends to the server" do
      server_api_token = "prod-bot-api-token-0123456789abcdef"

      System.put_env(%{
        "SERVER_BASE_URL" => "https://janus.example.com",
        "SERVER_API_TOKEN" => server_api_token
      })

      config = Config.Reader.read!(@runtime_file, env: :prod)

      assert get_in(config, [:bot, :server_api_token]) == server_api_token
    end
  end
end
