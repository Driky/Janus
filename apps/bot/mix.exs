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
      {:credo, "1.7.19", only: [:dev, :test], runtime: false}
    ]
  end
end
