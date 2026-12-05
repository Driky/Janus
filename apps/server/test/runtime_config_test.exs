defmodule Server.RuntimeConfigTest do
  # Reads config/runtime.exs for production, the way a release does when it
  # boots, and checks what it gives the endpoint.
  #
  # Not async: the tests set environment variables that runtime.exs reads.
  use ExUnit.Case, async: false

  @runtime_config "config/runtime.exs"

  # runtime.exs raises in production without these two.
  @required_env %{
    "DATABASE_URL" => "ecto://postgres:postgres@localhost/janus",
    "SECRET_KEY_BASE" => String.duplicate("a", 64)
  }

  setup do
    for {name, value} <- @required_env, do: put_env(name, value)
    :ok
  end

  for {label, bind_address, expected_ip} <- [
        {"dual-stack :: when BIND_ADDRESS is unset", nil, {0, 0, 0, 0, 0, 0, 0, 0}},
        {"dual-stack :: when BIND_ADDRESS is ::", "::", {0, 0, 0, 0, 0, 0, 0, 0}},
        {"IPv4 0.0.0.0 when BIND_ADDRESS is 0.0.0.0", "0.0.0.0", {0, 0, 0, 0}}
      ] do
    @tag bind_address: bind_address, expected_ip: expected_ip
    test "binds the endpoint to #{label}", %{bind_address: bind_address, expected_ip: expected_ip} do
      put_env("BIND_ADDRESS", bind_address)

      assert endpoint_ip() == expected_ip
    end
  end

  # BIND_ADDRESS is set by hand in Coolify, so a typo there must stop the
  # release at boot with a message that names the variable.
  test "refuses a BIND_ADDRESS that is not an IP address" do
    bind_address = "localhost"
    put_env("BIND_ADDRESS", bind_address)

    assert_raise RuntimeError, ~r/BIND_ADDRESS.*"localhost"/s, fn -> endpoint_ip() end
  end

  defp endpoint_ip do
    @runtime_config
    |> Config.Reader.read!(env: :prod)
    |> get_in([:janus_server, ServerWeb.Endpoint, :http, :ip])
  end

  # Sets an environment variable, or unsets it for nil, for the current test
  # only.
  defp put_env(name, value) do
    previous_value = System.get_env(name)
    restore_env(name, value)
    on_exit(fn -> restore_env(name, previous_value) end)
  end

  defp restore_env(name, nil), do: System.delete_env(name)
  defp restore_env(name, value), do: System.put_env(name, value)
end
