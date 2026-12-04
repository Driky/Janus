defmodule Server.DatabaseNameTest do
  # Every clone and git worktree of the repository uses the one Postgres of
  # compose.yaml. These tests read copies of config/ placed in different
  # checkouts, the way Mix reads it, and compare the database names each one
  # gets.
  use ExUnit.Case, async: true

  @config_directory "config"

  for env <- [:dev, :test] do
    @tag :tmp_dir
    @tag env: env
    test "gives each checkout its own #{env} database", %{tmp_dir: tmp_dir, env: env} do
      first_checkout = Path.join(tmp_dir, "janus")
      second_checkout = Path.join(tmp_dir, "janus-feature")

      first_name = database_name(first_checkout, env)
      second_name = database_name(second_checkout, env)

      refute first_name == second_name
    end
  end

  # Reads config/config.exs, and the env file it imports, from a copy of
  # config/ in the given checkout, and returns the Repo's database name.
  defp database_name(checkout, env) do
    config_directory = Path.join([checkout, "apps", "server", "config"])
    File.mkdir_p!(config_directory)
    File.cp_r!(@config_directory, config_directory)

    config_directory
    |> Path.join("config.exs")
    |> Config.Reader.read!(env: env)
    |> get_in([:janus_server, Server.Repo, :database])
  end
end
