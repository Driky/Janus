defmodule Bot.DiscordSetup.HttpcTest do
  use ExUnit.Case, async: true

  alias Bot.DiscordSetup.Httpc

  test "sends requests through the proxy HTTPS_PROXY names, except to the hosts in NO_PROXY" do
    env = %{"HTTPS_PROXY" => "http://127.0.0.1:3128", "NO_PROXY" => "localhost,.internal"}
    expected = [https_proxy: {{~c"127.0.0.1", 3128}, [~c"localhost", ~c".internal"]}]

    assert Httpc.proxy_options(env) == expected
  end

  test "connects directly when no proxy is set" do
    env = %{"HOME" => "/home/developer"}

    assert Httpc.proxy_options(env) == []
  end

  # Many Linux tools set only the lowercase names, and need no NO_PROXY.
  test "reads the lowercase proxy variables as well" do
    env = %{"https_proxy" => "http://proxy.internal:8080"}
    expected = [https_proxy: {{~c"proxy.internal", 8080}, []}]

    assert Httpc.proxy_options(env) == expected
  end

  # Mix ignores such a value too, rather than fail.
  test "connects directly when HTTPS_PROXY is not a URL with a host" do
    env = %{"HTTPS_PROXY" => "proxy-without-scheme"}

    assert Httpc.proxy_options(env) == []
  end
end
