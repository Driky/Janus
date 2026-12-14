defmodule Bot.MixProject do
  use Mix.Project

  def project do
    [
      app: :bot,
      version: "0.1.0",
      elixir: "~> 1.20",
      start_permanent: Mix.env() == :prod,
      elixirc_paths: elixirc_paths(Mix.env()),
      compilers: [:boundary] ++ Mix.compilers(),
      aliases: aliases(),
      deps: deps(),
      dialyzer: dialyzer()
    ]
  end

  # Dialyzer runs in the test environment (see cli/0), the one CI and
  # `mix test` use, so it reuses their build. The PLTs live in _plts/
  # (gitignored) rather than in _build or Mix's home, so CI can cache them on
  # their own: core/ holds the Erlang and Elixir PLTs, which change only
  # with the toolchain, and project/ the one with the dependencies. Their file
  # names carry the OTP and Elixir versions, so a toolchain change builds new
  # ones instead of reusing stale ones.
  defp dialyzer do
    [
      plt_core_path: "_plts/core",
      plt_local_path: "_plts/project",
      # Nostrum does not start in tests (see deps/0), so it is not in the test
      # environment's application tree; the bot's code calls it all the same.
      # gun, Nostrum's websocket client, is left out with it, and the
      # Nostrum.Struct.WSState type the health check reads names one of its
      # types. The setup task in dev/ calls Mix, and OTP's HTTP client and TLS
      # certificates, which the bot itself does not depend on. The test
      # support in test/support, compiled in the test environment, asserts
      # with ExUnit.
      plt_add_apps: [:nostrum, :gun, :mix, :inets, :ssl, :public_key, :ex_unit],
      # Beyond the default checks: ignored error returns, functions that can
      # only raise, and specs that disagree with the code in either direction.
      flags: [:error_handling, :extra_return, :missing_return, :underspecs, :unmatched_returns]
    ]
  end

  # dev/ holds developer tools, such as the `mix discord.setup` task, that the
  # bot never runs. It compiles in dev, where a developer runs them, and in
  # test, where their tests and Dialyzer need them, but not in prod: the
  # release holds none of their code, and `MIX_ENV=prod mix discord.setup`
  # finds no such task. test/support holds code the tests share.
  defp elixirc_paths(:test), do: ["lib", "dev", "test/support"]
  defp elixirc_paths(:dev), do: ["lib", "dev"]
  defp elixirc_paths(_env), do: ["lib"]

  def cli do
    [
      preferred_envs: [dialyzer: :test]
    ]
  end

  def application do
    [
      extra_applications: [:logger],
      mod: {Bot.Application, []}
    ]
  end

  defp deps do
    [
      # Nostrum connects to Discord as soon as it starts, so it does not start
      # in tests: they need no bot token and no network.
      {:nostrum,
       github: "Driky/nostrum",
       ref: "b74953242042192959fd1cf1b60400e72d8c0afe",
       runtime: Mix.env() != :test},
      {:boundary, "0.12.0", runtime: false},
      # The generated Elixir client, the bot's only way to the server. It
      # brings Req, its HTTP transport.
      {:client_ex, path: "../../packages/client_ex"},
      # The IANA time zone database Elixir's DateTime reads (config :elixir,
      # :time_zone_database), to write an event's time in its own zone, as
      # the server sends only UTC instants and the zone's name. Its data is
      # compiled in: it never downloads updates at runtime.
      {:tz, "0.28.4"},
      {:credo, "1.7.19", only: [:dev, :test], runtime: false},
      # Property-based tests. Also in dev, so `mix format` can import its
      # formatter rules (`check all` and `property` without parentheses).
      {:stream_data, "1.4.0", only: [:dev, :test]},
      {:dialyxir, "1.4.9", only: [:dev, :test], runtime: false},
      # Stands in for Discord's API and for the server in the consumer's
      # tests, with expectations checked per test process.
      {:mox, "1.3.2", only: :test},
      # A real HTTP server on a local port, standing in for the server in the
      # test that pings it through the real client.
      {:bypass, "2.1.0", only: :test}
    ]
  end

  defp aliases do
    [
      # The boundary compiler reports a wrong-way call as a warning and only
      # fails with --warnings-as-errors. Passing that flag to this compiler
      # alone makes every `mix compile` (and so `mix test`) fail on a
      # boundary violation, while other warnings stay warnings until the gate
      # runs `mix compile --warnings-as-errors`.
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
