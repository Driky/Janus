defmodule Server.MixProject do
  use Mix.Project

  def project do
    [
      app: :janus_server,
      version: "0.1.0",
      elixir: "~> 1.20",
      elixirc_paths: elixirc_paths(Mix.env()),
      compilers: [:boundary] ++ Mix.compilers(),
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
  # can cache them on their own, and not in priv/, which a release ships:
  # core/ holds the Erlang and Elixir PLTs, which change only with the
  # toolchain, and project/ the one with the dependencies. Their file names
  # carry the OTP and Elixir versions, so a toolchain change builds new ones
  # instead of reusing stale ones.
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
      preferred_envs: [dialyzer: :test]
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
      # Generates the UUIDv7 identifiers of new aggregates, such as PersonId.
      {:uniq, "0.6.3"},
      # The IANA time zone database Elixir's DateTime reads (config :elixir,
      # :time_zone_database), for an event's start in its organizer's zone.
      # Its data is compiled in: it never downloads updates at runtime, so a
      # newer database ships with a new release.
      {:tz, "0.28.4"},
      {:boundary, "0.12.0", runtime: false},
      {:credo, "1.7.19", only: [:dev, :test], runtime: false},
      # Property-based tests. Also in dev, so `mix format` can import its
      # formatter rules (`check all` and `property` without parentheses).
      {:stream_data, "1.4.0", only: [:dev, :test]},
      # Stands in for a context's ports, such as its repository, in the unit
      # tests of its use cases, with expectations checked per test process.
      {:mox, "1.3.2", only: :test},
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
      "api.check": ["api.gen", "api.drift"],
      # The boundary compiler reports a wrong-way call as a warning and only
      # fails with --warnings-as-errors. Passing that flag to this compiler
      # alone makes every `mix compile` (and so `mix test` and the code
      # reloader) fail on a boundary violation, while other warnings stay
      # warnings until the gate runs `mix compile --warnings-as-errors`.
      "compile.boundary": [
        &recompile_build_unseen_by_boundary/1,
        "compile.boundary --warnings-as-errors"
      ]
    ]
  end

  # Boundary only knows the modules it saw being compiled. A build made
  # before boundary was added (an older checkout, or a CI cache restored
  # from an older mix.lock) has no boundary manifests, so the modules it
  # does not recompile look unknown and their calls go unchecked. Dropping
  # the app's compiled modules and its Elixir manifest makes this one
  # compile rebuild the whole app.
  defp recompile_build_unseen_by_boundary(_args) do
    manifest_path = Mix.Project.manifest_path()
    elixir_manifest = Path.join(manifest_path, "compile.elixir")
    boundary_manifests = Path.wildcard(Path.join(manifest_path, "compile.boundary_*"))

    if File.exists?(elixir_manifest) and boundary_manifests == [] do
      File.rm_rf!(Mix.Project.compile_path())
      File.rm!(elixir_manifest)
    end
  end
end
