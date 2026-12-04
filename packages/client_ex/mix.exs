defmodule ClientEx.MixProject do
  use Mix.Project

  def project do
    [
      app: :client_ex,
      version: "0.1.0",
      elixir: "~> 1.20",
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps()
    ]
  end

  def application do
    []
  end

  defp deps do
    [
      # Only `mix generate` uses it, through oapi_generator's own Mix task
      # (`api.gen`). Being dev-only, it will not reach the bot once the bot
      # takes this package as a path dependency.
      {:oapi_generator, "0.4.0", only: :dev, runtime: false}
    ]
  end

  defp aliases do
    [
      # Regenerates the client from api/openapi.json (see config/config.exs),
      # then formats it so `mix format --check-formatted` passes on it. The
      # dependency check comes first so that a missing `mix deps.get` fails
      # before the old client is removed.
      generate: ["deps.loadpaths", &remove_generated_code/1, "api.gen default", "format"]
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
