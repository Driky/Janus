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
      releases: releases(),
      dialyzer: dialyzer()
    ]
  end

  # Dialyzer runs in the test environment (see cli/0), the one CI and
  # `mix test` use, so it reuses their build and also checks test/support. The
  # PLTs live in _plts/ (gitignored) rather than in _build or Mix's home, so CI
  # can cache them on their own, and not in priv/, which a release ships: core/ holds the Erlang and Elixir PLTs, which change only
  # with the toolchain, and project/ the one with the dependencies. Their file
  # names carry the OTP and Elixir versions, so a toolchain change builds new
  # ones instead of reusing stale ones.
  defp dialyzer do
    [
      plt_core_path: "_plts/core",
      plt_local_path: "_plts/project",
      # The api.spec Mix task calls Mix, and test/support calls ExUnit; neither
      # is a runtime dependency of the app.
      plt_add_apps: [:mix, :ex_unit],
      # Beyond the default checks: ignored error returns, functions that can
      # only raise, and specs that disagree with the code in either direction.
      flags: [:error_handling, :extra_return, :missing_return, :underspecs, :unmatched_returns]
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
      preferred_envs: [precommit: :test, dialyzer: :test]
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
      {:open_api_spex, "3.22.4"},
      {:dialyxir, "1.4.9", only: [:dev, :test], runtime: false}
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
      precommit: ["compile --warnings-as-errors", "deps.unlock --unused", "format", "test"]
    ]
  end
end
