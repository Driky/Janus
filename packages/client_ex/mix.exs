defmodule ClientEx.MixProject do
  use Mix.Project

  def project do
    [
      app: :client_ex,
      version: "0.1.0",
      elixir: "~> 1.20",
      start_permanent: Mix.env() == :prod,
      elixirc_paths: elixirc_paths(Mix.env()),
      aliases: aliases(),
      deps: deps(),
      dialyzer: dialyzer()
    ]
  end

  # test/support holds code the tests share, such as the schema modules that
  # stand in for generated ones. generator/ holds the generation step, the
  # processor and the renderer `mix generate` uses, which need oapi_generator,
  # a dev and test dependency: it compiles in test too, for its own tests.
  defp elixirc_paths(:test), do: ["lib", "test/support", "generator"]
  defp elixirc_paths(:dev), do: ["lib", "generator"]
  defp elixirc_paths(_env), do: ["lib"]

  # Dialyzer runs in the test environment (see cli/0), like the bot's, and
  # keeps its PLTs in _plts/ (gitignored) so CI can cache them on their own:
  # core/ holds the Erlang and Elixir PLTs, project/ the one with the
  # dependencies. generator/ compiles in test, so the PLT also holds Mix and
  # oapi_generator, which it calls.
  defp dialyzer do
    [
      plt_add_apps: [:mix, :oapi_generator],
      plt_core_path: "_plts/core",
      plt_local_path: "_plts/project",
      ignore_warnings: ".dialyzer_ignore.exs",
      flags: [:error_handling, :extra_return, :missing_return, :underspecs, :unmatched_returns]
    ]
  end

  def cli do
    [
      preferred_envs: [dialyzer: :test]
    ]
  end

  def application do
    []
  end

  defp deps do
    [
      # Only `mix generate` uses it, through `mix client.gen` (generator/),
      # and the tests of generator/. Being dev and test only, it does not
      # reach the bot, which takes this package as a path dependency.
      {:oapi_generator, "0.4.0", only: [:dev, :test], runtime: false},
      # The HTTP transport of Janus.Client.Client. A runtime dependency, so the
      # bot gets it through this package.
      {:req, "0.7.5"},
      # A real HTTP server on a local port for the transport's tests, so they
      # go through real sockets: refused connections, slow answers, real
      # status codes and bodies.
      {:bypass, "2.1.0", only: :test},
      {:credo, "1.7.19", only: [:dev, :test], runtime: false},
      {:dialyxir, "1.4.9", only: [:dev, :test], runtime: false}
    ]
  end

  defp aliases do
    [
      # Regenerates the client from api/openapi.json (see config/config.exs),
      # then formats it so `mix format --check-formatted` passes on it. The
      # dependency check comes first so that a missing `mix deps.get` fails
      # before the old client is removed. `client.gen` (generator/) runs
      # oapi_generator so that it also reaches the schemas no operation
      # references, such as the domain events.
      generate: ["deps.loadpaths", &remove_generated_code/1, "client.gen default", "format"]
    ]
  end

  # Empties the folder oapi_generator writes to (`output.location` in
  # config/config.exs), so that a schema or operation removed from the spec
  # does not leave a stale module behind. Keep hand-written code out of it.
  defp remove_generated_code(_args) do
    generated_path =
      :oapi_generator
      |> Application.fetch_env!(:default)
      |> get_in([:output, :location])

    File.rm_rf!(generated_path)
  end
end
