defmodule Server.RuntimeConfigTest do
  # Sets environment variables, which the whole VM shares.
  use ExUnit.Case, async: false

  @runtime_config Path.expand("../config/runtime.exs", __DIR__)

  # What production must set before config/runtime.exs can be read; the
  # values only need the right shape.
  @required_env %{
    "DATABASE_URL" => "ecto://janus:secret@db.internal/janus",
    "SECRET_KEY_BASE" => String.duplicate("k", 64)
  }

  setup do
    previous_env = Map.new(@required_env, fn {name, _value} -> {name, System.get_env(name)} end)
    System.put_env(@required_env)
    on_exit(fn -> Enum.each(previous_env, &restore_env/1) end)
  end

  # Coolify's default Docker networks have no IPv6, so binding the IPv6
  # wildcard there fails with :eafnosupport and the release never starts.
  test "binds the production endpoint to every IPv4 address" do
    ipv4_any = {0, 0, 0, 0}

    config = Config.Reader.read!(@runtime_config, env: :prod)

    assert config[:janus_server][ServerWeb.Endpoint][:http][:ip] == ipv4_any
  end

  defp restore_env({name, nil}), do: System.delete_env(name)
  defp restore_env({name, value}), do: System.put_env(name, value)
end
