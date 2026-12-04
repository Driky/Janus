defmodule Server.MixProject do
  use Mix.Project

  def project do
    [
      app: :janus_server,
      version: "0.1.0",
      elixir: "~> 1.17",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps(),
      listeners: [Phoenix.CodeReloader],
      releases: releases()
    ]
  end

  # The release is named server, so its start script is bin/server and
  # migrations run with `bin/server eval "Server.Release.migrate()"`.
  defp releases do
    [server: []]
  end

  # Configuration for the OTP application.
  #
  # Type `mix help compile.app` for more information.
  def application do
    [
      mod: {Server.Application, []},
      extra_applications: [:logger, :runtime_tools]
    ]
  end

  def cli do
    [
      preferred_envs: [precommit: :test]
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Specifies your project dependencies.
  #
  # Type `mix help deps` for examples and options.
  defp deps do
    [
      {:phoenix, "~> 1.8.17"},
      {:phoenix_ecto, "~> 4.5"},
      {:ecto_sql, "~> 3.13"},
      {:postgrex, ">= 0.0.0"},
      {:telemetry_metrics, "~> 1.0"},
      {:telemetry_poller, "~> 1.0"},
      {:jason, "~> 1.2"},
      {:bandit, "~> 1.5"},
      {:open_api_spex, "3.22.4"}
    ]
  end

  # Aliases are shortcuts or tasks specific to the current project.
  # For example, to install project dependencies and perform other setup tasks, run:
  #
  #     $ mix setup
  #
  # See the documentation for `Mix` for more info on aliases.
  defp aliases do
    [
      setup: ["deps.get", "ecto.setup"],
      "ecto.setup": ["ecto.create", "ecto.migrate", "run priv/repo/seeds.exs"],
      "ecto.reset": ["ecto.drop", "ecto.setup"],
      test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"],
      precommit: ["compile --warnings-as-errors", "deps.unlock --unused", "format", "test"],
      # Regenerates api/openapi.json and both clients generated from it. The
      # forced compile comes first because Mix detects changed sources by
      # modification time and size, so an edit that keeps both (same second,
      # same length) is missed and would write a stale spec. It has to be an
      # alias: a task in this project only runs after Mix has compiled the
      # project to find it, so a compile inside the task would be a no-op.
      "api.gen": ["compile --force", "api.spec", "api.gen.clients"],
      # The contract drift check that CI runs: regenerates the spec and both
      # clients, then fails if they differ from the last commit. When it
      # fails, run `mix api.gen` and commit the result.
      "api.check": ["api.gen", "api.drift"]
    ]
  end
end
