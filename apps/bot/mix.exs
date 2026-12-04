defmodule Bot.MixProject do
  use Mix.Project

  def project do
    [
      app: :bot,
      version: "0.1.0",
      elixir: "~> 1.20",
      start_permanent: Mix.env() == :prod,
      deps: deps()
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
      # Property-based tests. Also in dev, so `mix format` can import its
      # formatter rules (`check all` and `property` without parentheses).
      {:stream_data, "1.4.0", only: [:dev, :test]}
    ]
  end
end
