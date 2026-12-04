defmodule Bot.MixProject do
  use Mix.Project

  def project do
    [
      app: :bot,
      version: "0.1.0",
      elixir: "~> 1.20",
      start_permanent: Mix.env() == :prod,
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
      plt_add_apps: [:nostrum],
      # Beyond the default checks: ignored error returns, functions that can
      # only raise, and specs that disagree with the code in either direction.
      flags: [:error_handling, :extra_return, :missing_return, :underspecs, :unmatched_returns]
    ]
  end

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
      {:nostrum, "0.10.4", runtime: Mix.env() != :test},
      {:dialyxir, "1.4.9", only: [:dev, :test], runtime: false}
    ]
  end
end
